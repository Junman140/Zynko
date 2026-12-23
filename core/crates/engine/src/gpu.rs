//! GPU compositor on wgpu (D3D12 on Windows, Vulkan on Linux, Metal on macOS).
//!
//! It draws the same [`Plan`] as the CPU compositor, with the same maths:
//! bilinear sampling, the tracking crop as texture coordinates, opacity
//! blending for mixes and a black quad for fade to black. Each source frame
//! is uploaded once, however many views show it. Program, Preview and the
//! multiview are read back to memory for the NDI sender and the screens.
//! Readback is double-buffered: each call submits this frame and returns the
//! one before, so the GPU draws while the CPU copies. That is one frame of
//! delay; the very first call returns blank views. A later step hands the
//! screens the textures directly.

use std::collections::HashMap;
use std::sync::Arc;

use bytemuck::{Pod, Zeroable};

use crate::InputId;
use crate::compositor::{
    BufferPool, Compositor, CpuCompositorConfig, RenderedViews, grid, palette,
};
use crate::frame::VideoFrame;
use crate::plan::{Crop, Plan, TileState};
use crate::store::Sample;

const FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Bgra8Unorm;

const SHADER: &str = r#"
struct Quad {
    @location(0) pos: vec4f,
    @location(1) uv: vec4f,
    @location(2) tint: vec4f,
};

struct Out {
    @builtin(position) p: vec4f,
    @location(0) uv: vec2f,
    @location(1) tint: vec4f,
};

@vertex
fn vs(@builtin(vertex_index) i: u32, q: Quad) -> Out {
    var corners = array<vec2f, 6>(
        vec2f(0.0, 0.0), vec2f(1.0, 0.0), vec2f(0.0, 1.0),
        vec2f(0.0, 1.0), vec2f(1.0, 0.0), vec2f(1.0, 1.0),
    );
    let k = corners[i];
    var o: Out;
    o.p = vec4f(mix(q.pos.x, q.pos.z, k.x), mix(q.pos.y, q.pos.w, k.y), 0.0, 1.0);
    o.uv = vec2f(mix(q.uv.x, q.uv.z, k.x), mix(q.uv.y, q.uv.w, k.y));
    o.tint = q.tint;
    return o;
}

@group(0) @binding(0) var tex: texture_2d<f32>;
@group(0) @binding(1) var smp: sampler;

@fragment
fn fs(v: Out) -> @location(0) vec4f {
    let c = textureSample(tex, smp, v.uv);
    return vec4f(c.rgb * v.tint.rgb, v.tint.a);
}
"#;

#[derive(Debug)]
pub enum GpuError {
    NoAdapter(String),
    Device(String),
}

impl std::fmt::Display for GpuError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            GpuError::NoAdapter(e) => write!(f, "no GPU adapter: {e}"),
            GpuError::Device(e) => write!(f, "GPU device failed: {e}"),
        }
    }
}

impl std::error::Error for GpuError {}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct Quad {
    /// Destination in clip space: x0, y0, x1, y1.
    pos: [f32; 4],
    /// Source texture coordinates: u0, v0, u1, v1.
    uv: [f32; 4],
    /// Colour multiplier, and opacity in the last channel.
    tint: [f32; 4],
}

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Tex {
    Source(InputId),
    White,
}

struct Draw {
    tex: Tex,
    quad: Quad,
}

struct SourceTexture {
    texture: wgpu::Texture,
    bind: wgpu::BindGroup,
    size: (u32, u32),
    /// Address of the frame last uploaded, so a held frame is not re-sent.
    uploaded: usize,
}

struct Target {
    texture: wgpu::Texture,
    view: wgpu::TextureView,
    /// Two readback buffers, used in turn.
    readback: [wgpu::Buffer; 2],
    size: (u32, u32),
    padded_row: u32,
    pool: BufferPool,
}

impl Target {
    fn new(device: &wgpu::Device, (w, h): (u32, u32), label: &str) -> Self {
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some(label),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        let view = texture.create_view(&wgpu::TextureViewDescriptor::default());
        let padded_row = (w * 4).div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT)
            * wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
        let readback = [0, 1].map(|_| {
            device.create_buffer(&wgpu::BufferDescriptor {
                label: Some(label),
                size: padded_row as u64 * h as u64,
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                mapped_at_creation: false,
            })
        });
        Self {
            texture,
            view,
            readback,
            size: (w, h),
            padded_row,
            pool: BufferPool::default(),
        }
    }
}

pub struct GpuCompositor {
    device: wgpu::Device,
    queue: wgpu::Queue,
    pipeline: wgpu::RenderPipeline,
    layout: wgpu::BindGroupLayout,
    sampler: wgpu::Sampler,
    white: wgpu::BindGroup,
    sources: HashMap<InputId, SourceTexture>,
    quads: wgpu::Buffer,
    quad_capacity: usize,
    program: Target,
    preview: Target,
    multiview: Option<Target>,
    adapter: String,
    /// Readback slot the next frame copies into.
    slot: usize,
    /// The frame submitted last call, still to be read: its slot and index.
    pending: Option<(usize, Option<wgpu::SubmissionIndex>)>,
}

fn colour([b, g, r, _]: [u8; 4]) -> [f32; 3] {
    [r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0]
}

/// A quad covering `rect` (pixels) of a `size` target, showing `crop` of
/// its texture with `tint` and `opacity`.
fn quad(size: (u32, u32), rect: [u32; 4], crop: Crop, tint: [f32; 3], opacity: f32) -> Quad {
    let (w, h) = (size.0 as f32, size.1 as f32);
    let [x, y, rw, rh] = rect.map(|v| v as f32);
    Quad {
        pos: [
            x / w * 2.0 - 1.0,
            1.0 - y / h * 2.0,
            (x + rw) / w * 2.0 - 1.0,
            1.0 - (y + rh) / h * 2.0,
        ],
        uv: [crop.x, crop.y, crop.x + crop.w, crop.y + crop.h],
        tint: [tint[0], tint[1], tint[2], opacity.clamp(0.0, 1.0)],
    }
}

impl GpuCompositor {
    pub fn new(config: CpuCompositorConfig) -> Result<Self, GpuError> {
        pollster::block_on(Self::create(config))
    }

    /// The GPU in use, for the hub's status line and logs.
    pub fn adapter_name(&self) -> &str {
        &self.adapter
    }

    async fn create(config: CpuCompositorConfig) -> Result<Self, GpuError> {
        let instance =
            wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle_from_env());
        let adapter = instance
            .request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                force_fallback_adapter: false,
                compatible_surface: None,
                apply_limit_buckets: false,
            })
            .await
            .map_err(|e| GpuError::NoAdapter(e.to_string()))?;
        let info = adapter.get_info();
        let (device, queue) = adapter
            .request_device(&wgpu::DeviceDescriptor {
                label: Some("zynko-compositor"),
                ..Default::default()
            })
            .await
            .map_err(|e| GpuError::Device(e.to_string()))?;

        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("zynko-quad"),
            source: wgpu::ShaderSource::Wgsl(SHADER.into()),
        });
        let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("zynko-source"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering),
                    count: None,
                },
            ],
        });
        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("zynko-quad"),
            bind_group_layouts: &[Some(&layout)],
            immediate_size: 0,
        });
        let attributes = wgpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4, 2 => Float32x4];
        let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("zynko-quad"),
            layout: Some(&pipeline_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs"),
                compilation_options: Default::default(),
                buffers: &[Some(wgpu::VertexBufferLayout {
                    array_stride: std::mem::size_of::<Quad>() as u64,
                    step_mode: wgpu::VertexStepMode::Instance,
                    attributes: &attributes,
                })],
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs"),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format: FORMAT,
                    blend: Some(wgpu::BlendState {
                        color: wgpu::BlendComponent {
                            src_factor: wgpu::BlendFactor::SrcAlpha,
                            dst_factor: wgpu::BlendFactor::OneMinusSrcAlpha,
                            operation: wgpu::BlendOperation::Add,
                        },
                        // Keep the opaque alpha the clear wrote.
                        alpha: wgpu::BlendComponent {
                            src_factor: wgpu::BlendFactor::Zero,
                            dst_factor: wgpu::BlendFactor::One,
                            operation: wgpu::BlendOperation::Add,
                        },
                    }),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            multiview_mask: None,
            cache: None,
        });
        let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("zynko-bilinear"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });

        let white_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("zynko-white"),
            size: wgpu::Extent3d {
                width: 1,
                height: 1,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
            view_formats: &[],
            texture_binding_view_dimension: None,
        });
        write_texture(&queue, &white_tex, 1, 1, &[255, 255, 255, 255]);
        let white = bind(&device, &layout, &white_tex, &sampler);

        let quad_capacity = 64;
        let quads = quad_buffer(&device, quad_capacity);
        Ok(Self {
            program: Target::new(&device, config.program, "zynko-program"),
            preview: Target::new(&device, config.preview, "zynko-preview"),
            multiview: config
                .multiview
                .map(|size| Target::new(&device, size, "zynko-multiview")),
            device,
            queue,
            pipeline,
            layout,
            sampler,
            white,
            sources: HashMap::new(),
            quads,
            quad_capacity,
            adapter: format!("{} ({:?})", info.name, info.backend),
            slot: 0,
            pending: None,
        })
    }

    /// Uploads the input's newest frame if it changed; false if it has none.
    fn upload(&mut self, input: InputId, sample: &Sample) -> bool {
        let Some(frame) = sample.frame() else {
            return false;
        };
        let size = (frame.width, frame.height);
        let address = Arc::as_ptr(frame) as usize;
        let needs_new = self.sources.get(&input).is_none_or(|s| s.size != size);
        if needs_new {
            let texture = self.device.create_texture(&wgpu::TextureDescriptor {
                label: Some("zynko-source"),
                size: wgpu::Extent3d {
                    width: size.0,
                    height: size.1,
                    depth_or_array_layers: 1,
                },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format: FORMAT,
                usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
                view_formats: &[],
                texture_binding_view_dimension: None,
            });
            let bind = bind(&self.device, &self.layout, &texture, &self.sampler);
            self.sources.insert(
                input,
                SourceTexture {
                    texture,
                    bind,
                    size,
                    uploaded: 0,
                },
            );
        }
        let source = self.sources.get_mut(&input).expect("just inserted");
        if source.uploaded != address {
            write_texture(&self.queue, &source.texture, size.0, size.1, &frame.data);
            source.uploaded = address;
        }
        true
    }

    fn plan_draws(&mut self, plan: &Plan, source: &dyn Fn(InputId) -> Sample) -> [Vec<Draw>; 3] {
        let mut ready: HashMap<InputId, bool> = HashMap::new();
        let mut has = |this: &mut Self, id: InputId| {
            *ready
                .entry(id)
                .or_insert_with(|| this.upload(id, &source(id)))
        };

        let ps = self.program.size;
        let mut program = Vec::new();
        for layer in &plan.program {
            if has(self, layer.input) {
                program.push(Draw {
                    tex: Tex::Source(layer.input),
                    quad: quad(ps, [0, 0, ps.0, ps.1], layer.crop, [1.0; 3], layer.opacity),
                });
            }
        }
        if plan.black > 0.0 {
            program.push(Draw {
                tex: Tex::White,
                quad: quad(ps, [0, 0, ps.0, ps.1], Crop::FULL, [0.0; 3], plan.black),
            });
        }

        let vs = self.preview.size;
        let mut preview = Vec::new();
        if let Some(layer) = plan.preview {
            preview.push(if has(self, layer.input) {
                Draw {
                    tex: Tex::Source(layer.input),
                    quad: quad(vs, [0, 0, vs.0, vs.1], layer.crop, [1.0; 3], 1.0),
                }
            } else {
                Draw {
                    tex: Tex::White,
                    quad: quad(
                        vs,
                        [0, 0, vs.0, vs.1],
                        Crop::FULL,
                        colour(palette::SLATE),
                        1.0,
                    ),
                }
            });
        }

        let mut multiview = Vec::new();
        if let Some(ms) = self.multiview.as_ref().map(|t| t.size) {
            for (tile, cell) in plan.tiles.iter().zip(grid(plan.tiles.len(), ms.0, ms.1)) {
                let edge = match tile.state {
                    TileState::Live => palette::LIVE,
                    TileState::Next => palette::NEXT,
                    TileState::Idle => palette::IDLE,
                };
                multiview.push(Draw {
                    tex: Tex::White,
                    quad: quad(
                        ms,
                        [cell.x, cell.y, cell.w, cell.h],
                        Crop::FULL,
                        colour(edge),
                        1.0,
                    ),
                });
                let border = (cell.w / 80).max(2);
                let inner = cell.inset(border);
                let rect = [inner.x, inner.y, inner.w, inner.h];
                multiview.push(if has(self, tile.input) {
                    Draw {
                        tex: Tex::Source(tile.input),
                        quad: quad(ms, rect, tile.crop, [1.0; 3], 1.0),
                    }
                } else {
                    Draw {
                        tex: Tex::White,
                        quad: quad(ms, rect, Crop::FULL, colour(palette::SLATE), 1.0),
                    }
                });
            }
        }
        [program, preview, multiview]
    }
}

fn quad_buffer(device: &wgpu::Device, capacity: usize) -> wgpu::Buffer {
    device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("zynko-quads"),
        size: (capacity * std::mem::size_of::<Quad>()) as u64,
        usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    })
}

fn bind(
    device: &wgpu::Device,
    layout: &wgpu::BindGroupLayout,
    texture: &wgpu::Texture,
    sampler: &wgpu::Sampler,
) -> wgpu::BindGroup {
    let view = texture.create_view(&wgpu::TextureViewDescriptor::default());
    device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: Some("zynko-source"),
        layout,
        entries: &[
            wgpu::BindGroupEntry {
                binding: 0,
                resource: wgpu::BindingResource::TextureView(&view),
            },
            wgpu::BindGroupEntry {
                binding: 1,
                resource: wgpu::BindingResource::Sampler(sampler),
            },
        ],
    })
}

fn write_texture(queue: &wgpu::Queue, texture: &wgpu::Texture, w: u32, h: u32, data: &[u8]) {
    queue.write_texture(
        wgpu::TexelCopyTextureInfo {
            texture,
            mip_level: 0,
            origin: wgpu::Origin3d::ZERO,
            aspect: wgpu::TextureAspect::All,
        },
        data,
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(w * 4),
            rows_per_image: Some(h),
        },
        wgpu::Extent3d {
            width: w,
            height: h,
            depth_or_array_layers: 1,
        },
    );
}

impl Compositor for GpuCompositor {
    fn render(&mut self, plan: &Plan, source: &dyn Fn(InputId) -> Sample) -> RenderedViews {
        let draws = self.plan_draws(plan, source);
        let all: Vec<Quad> = draws.iter().flatten().map(|d| d.quad).collect();
        if all.len() > self.quad_capacity {
            self.quad_capacity = all.len().next_power_of_two();
            self.quads = quad_buffer(&self.device, self.quad_capacity);
        }
        if !all.is_empty() {
            self.queue
                .write_buffer(&self.quads, 0, bytemuck::cast_slice(&all));
        }

        let ink = colour(palette::INK);
        let clear = wgpu::Color {
            r: ink[0] as f64,
            g: ink[1] as f64,
            b: ink[2] as f64,
            a: 1.0,
        };
        let slot = self.slot;
        let mut encoder = self
            .device
            .create_command_encoder(&wgpu::CommandEncoderDescriptor {
                label: Some("zynko-frame"),
            });
        let targets: Vec<&Target> = [
            Some(&self.program),
            Some(&self.preview),
            self.multiview.as_ref(),
        ]
        .into_iter()
        .flatten()
        .collect();
        let mut first = 0u32;
        for (target, list) in targets.iter().zip(&draws) {
            {
                let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("zynko-view"),
                    color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                        view: &target.view,
                        depth_slice: None,
                        resolve_target: None,
                        ops: wgpu::Operations {
                            load: wgpu::LoadOp::Clear(clear),
                            store: wgpu::StoreOp::Store,
                        },
                    })],
                    depth_stencil_attachment: None,
                    timestamp_writes: None,
                    occlusion_query_set: None,
                    multiview_mask: None,
                });
                pass.set_pipeline(&self.pipeline);
                pass.set_vertex_buffer(0, self.quads.slice(..));
                for (i, draw) in list.iter().enumerate() {
                    let group = match draw.tex {
                        Tex::White => &self.white,
                        Tex::Source(id) => &self.sources[&id].bind,
                    };
                    pass.set_bind_group(0, group, &[]);
                    let n = first + i as u32;
                    pass.draw(0..6, n..n + 1);
                }
            }
            first += list.len() as u32;
            encoder.copy_texture_to_buffer(
                wgpu::TexelCopyTextureInfo {
                    texture: &target.texture,
                    mip_level: 0,
                    origin: wgpu::Origin3d::ZERO,
                    aspect: wgpu::TextureAspect::All,
                },
                wgpu::TexelCopyBufferInfo {
                    buffer: &target.readback[slot],
                    layout: wgpu::TexelCopyBufferLayout {
                        offset: 0,
                        bytes_per_row: Some(target.padded_row),
                        rows_per_image: Some(target.size.1),
                    },
                },
                wgpu::Extent3d {
                    width: target.size.0,
                    height: target.size.1,
                    depth_or_array_layers: 1,
                },
            );
        }
        let submitted = self.queue.submit([encoder.finish()]);
        for target in &targets {
            target.readback[slot].map_async(wgpu::MapMode::Read, .., |r| r.expect("readback maps"));
        }

        // Hand back the frame before this one while the GPU draws this one.
        self.slot = 1 - slot;
        let Some((read_slot, index)) = self.pending.replace((slot, submitted)) else {
            return self.blank();
        };
        self.device
            .poll(wgpu::PollType::Wait {
                submission_index: index,
                timeout: None,
            })
            .expect("GPU finishes the frame");
        let mut views = [
            Some(&mut self.program),
            Some(&mut self.preview),
            self.multiview.as_mut(),
        ]
        .into_iter()
        .flatten()
        .map(|t| read(t, read_slot));
        RenderedViews {
            program: views.next().expect("program"),
            preview: views.next().expect("preview"),
            multiview: views.next(),
        }
    }
}

impl GpuCompositor {
    fn blank(&self) -> RenderedViews {
        let frame = |(w, h): (u32, u32)| VideoFrame::solid(w, h, palette::INK);
        RenderedViews {
            program: frame(self.program.size),
            preview: frame(self.preview.size),
            multiview: self.multiview.as_ref().map(|t| frame(t.size)),
        }
    }
}

impl Drop for GpuCompositor {
    fn drop(&mut self) {
        // Let a mapping still in flight finish before the buffers go.
        let _ = self.device.poll(wgpu::PollType::wait_indefinitely());
    }
}

fn read(target: &mut Target, slot: usize) -> VideoFrame {
    let (w, h) = target.size;
    let row = w as usize * 4;
    let mut out = target.pool.take(w, h);
    {
        let data = Arc::get_mut(&mut out).expect("pool hands out unique buffers");
        let mapped = target.readback[slot]
            .get_mapped_range(..)
            .expect("readback is mapped");
        for (y, dst) in data.chunks_exact_mut(row).enumerate() {
            let start = y * target.padded_row as usize;
            dst.copy_from_slice(&mapped[start..start + row]);
        }
    }
    target.readback[slot].unmap();
    target.pool.keep(&out);
    VideoFrame {
        width: w,
        height: h,
        data: out,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::compositor::CpuCompositor;
    use crate::switcher::{Command, Switcher};
    use crate::testsrc;

    fn config() -> CpuCompositorConfig {
        CpuCompositorConfig {
            program: (320, 180),
            preview: (160, 90),
            multiview: Some((320, 180)),
        }
    }

    fn gpu() -> Option<GpuCompositor> {
        match GpuCompositor::new(config()) {
            Ok(g) => {
                eprintln!("GPU: {}", g.adapter_name());
                Some(g)
            }
            Err(e) => {
                eprintln!("skipping GPU test: {e}");
                None
            }
        }
    }

    fn close(a: &VideoFrame, b: &VideoFrame) -> (u32, f64) {
        assert_eq!((a.width, a.height), (b.width, b.height));
        let mut worst = 0u32;
        let mut total = 0u64;
        for (x, y) in a.data.iter().zip(b.data.iter()) {
            let d = (*x as i32 - *y as i32).unsigned_abs();
            worst = worst.max(d);
            total += d as u64;
        }
        (worst, total as f64 / a.data.len() as f64)
    }

    #[test]
    fn matches_the_cpu_compositor() {
        let Some(mut gpu) = gpu() else { return };
        let mut cpu = CpuCompositor::new(config());
        let inputs: Vec<InputId> = (1..=3).map(InputId).collect();
        let frames: HashMap<InputId, Arc<VideoFrame>> = inputs
            .iter()
            .enumerate()
            .map(|(n, id)| (*id, Arc::new(testsrc::pattern(640, 360, 7, n as u32))))
            .collect();
        let src = |id| frames.get(&id).cloned().map_or(Sample::Lost, Sample::Fresh);
        let mut s = Switcher::new();
        s.apply(Command::SetPreview(inputs[0]));
        s.apply(Command::Cut);
        s.apply(Command::SetPreview(inputs[1]));
        s.apply(Command::Auto { frames: 10 });
        for _ in 0..4 {
            s.tick();
        }
        let crops = HashMap::from([(
            inputs[1],
            Crop {
                x: 0.2,
                y: 0.1,
                w: 0.5,
                h: 0.5,
            },
        )]);
        let mut with_lost = inputs.clone();
        with_lost.push(InputId(9));
        let plan = Plan::build(&s, &with_lost, &crops);
        gpu.render(&plan, &src); // first call: blank
        let a = gpu.render(&plan, &src); // later calls: the frame before
        let b = cpu.render(&plan, &src);
        for (name, x, y) in [
            ("program", &a.program, &b.program),
            ("preview", &a.preview, &b.preview),
            (
                "multiview",
                a.multiview.as_ref().unwrap(),
                b.multiview.as_ref().unwrap(),
            ),
        ] {
            let (worst, mean) = close(x, y);
            eprintln!("{name}: worst {worst}, mean {mean:.2}");
            assert!(mean < 1.5, "{name} differs on average by {mean}");
            assert!(worst <= 40, "{name} differs by up to {worst}");
        }
    }

    #[test]
    fn fade_to_black_and_held_frames() {
        let Some(mut gpu) = gpu() else { return };
        let id = InputId(1);
        let frame = Arc::new(VideoFrame::solid(64, 36, [0, 0, 200, 255]));
        let mut s = Switcher::new();
        s.apply(Command::SetPreview(id));
        s.apply(Command::Cut);
        let plan = Plan::build(&s, &[id], &HashMap::new());
        let src = |_| Sample::Held(frame.clone());
        let v = gpu.render(&plan, &src);
        assert_eq!(
            v.program.pixel(100, 100),
            palette::INK,
            "first call is blank"
        );
        let v = gpu.render(&plan, &src);
        assert_eq!(v.program.pixel(100, 100), [0, 0, 200, 255]);
        s.apply(Command::FadeToBlack { frames: 1 });
        s.tick();
        let black = Plan::build(&s, &[id], &HashMap::new());
        let v = gpu.render(&black, &src);
        assert_eq!(
            v.program.pixel(100, 100),
            [0, 0, 200, 255],
            "one frame late"
        );
        let v = gpu.render(&black, &src);
        assert_eq!(v.program.pixel(100, 100), [0, 0, 0, 255]);
    }
}

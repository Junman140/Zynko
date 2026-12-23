//! Compositors turn a [`Plan`] into pictures: Program (what goes on air),
//! Preview, and the multiview grid.
//!
//! [`CpuCompositor`] is the reference and fallback: bilinear scaling with
//! fixed-point maths, rows spread over all cores, and output buffers reused
//! once nobody holds them. A GPU compositor implements the same trait.

use std::sync::Arc;

use rayon::prelude::*;

use crate::InputId;
use crate::clock::FrameRate;
use crate::frame::VideoFrame;
use crate::plan::{Crop, Plan, TileState};
use crate::store::Sample;

/// The pictures made for one frame.
#[derive(Clone, Debug)]
pub struct RenderedViews {
    pub program: VideoFrame,
    pub preview: VideoFrame,
    pub multiview: Option<VideoFrame>,
}

pub trait Compositor: Send {
    fn render(&mut self, plan: &Plan, source: &dyn Fn(InputId) -> Sample) -> RenderedViews;

    /// Told the output rate at start and whenever it changes.
    fn set_rate(&mut self, _rate: FrameRate) {}
}

/// BGRA colours from the Live Dot palette.
pub mod palette {
    pub const INK: [u8; 4] = [0x10, 0x0E, 0x0E, 0xFF];
    pub const SLATE: [u8; 4] = [0x22, 0x1E, 0x1E, 0xFF];
    pub const LIVE: [u8; 4] = [0x4A, 0x3B, 0xFF, 0xFF];
    pub const NEXT: [u8; 4] = [0x76, 0xD5, 0x2B, 0xFF];
    pub const IDLE: [u8; 4] = [0x35, 0x2E, 0x2E, 0xFF];
}

#[derive(Clone, Copy, Debug)]
pub struct CpuCompositorConfig {
    pub program: (u32, u32),
    pub preview: (u32, u32),
    pub multiview: Option<(u32, u32)>,
}

pub struct CpuCompositor {
    config: CpuCompositorConfig,
    /// Its own worker threads, fewer than the cores, so NDI's encoders and
    /// the inputs always have CPU left.
    pool: Arc<rayon::ThreadPool>,
    program_pool: BufferPool,
    preview_pool: BufferPool,
    multiview_pool: BufferPool,
    /// Preview and multiview are for people, who don't need more than 30
    /// pictures a second: above that they are drawn every other frame.
    secondary_every: u64,
    frame: u64,
    last_secondary: Option<(VideoFrame, Option<VideoFrame>)>,
}

impl CpuCompositor {
    /// Uses half the cores (at least two).
    pub fn new(config: CpuCompositorConfig) -> Self {
        let cores = std::thread::available_parallelism().map_or(4, |n| n.get());
        Self::with_threads(config, (cores / 2).max(2))
    }

    pub fn with_threads(config: CpuCompositorConfig, threads: usize) -> Self {
        let pool = rayon::ThreadPoolBuilder::new()
            .num_threads(threads.max(1))
            .thread_name(|i| format!("zynko-compose-{i}"))
            .build()
            .expect("compositor threads start");
        Self {
            config,
            pool: Arc::new(pool),
            program_pool: BufferPool::default(),
            preview_pool: BufferPool::default(),
            multiview_pool: BufferPool::default(),
            secondary_every: 1,
            frame: 0,
            last_secondary: None,
        }
    }
}

impl Compositor for CpuCompositor {
    fn render(&mut self, plan: &Plan, source: &dyn Fn(InputId) -> Sample) -> RenderedViews {
        // Look every input up here, then compose on the compositor's own
        // threads from that snapshot.
        let mut samples = std::collections::HashMap::new();
        let wanted = plan
            .program
            .iter()
            .map(|l| l.input)
            .chain(plan.preview.map(|l| l.input))
            .chain(plan.tiles.iter().map(|t| t.input));
        for id in wanted {
            samples.entry(id).or_insert_with(|| source(id));
        }
        let pool = self.pool.clone();
        pool.install(|| self.render_here(plan, &samples))
    }

    fn set_rate(&mut self, rate: FrameRate) {
        self.secondary_every = if rate.num as f64 / rate.den as f64 > 31.0 {
            2
        } else {
            1
        };
    }
}

impl CpuCompositor {
    pub fn threads(&self) -> usize {
        self.pool.current_num_threads()
    }

    fn render_here(
        &mut self,
        plan: &Plan,
        samples: &std::collections::HashMap<InputId, Sample>,
    ) -> RenderedViews {
        let source = |id: InputId| samples.get(&id).cloned().unwrap_or(Sample::Lost);
        let (pw, ph) = self.config.program;
        let mut program = self.program_pool.take(pw, ph);
        {
            let buf = Arc::get_mut(&mut program).expect("pool hands out unique buffers");
            fill(buf, palette::INK);
            for layer in &plan.program {
                if let Some(frame) = source(layer.input).frame() {
                    draw_scaled(
                        buf,
                        pw,
                        ph,
                        Rect::full(pw, ph),
                        frame,
                        layer.crop,
                        layer.opacity,
                    );
                }
            }
            if plan.black > 0.0 {
                darken(buf, plan.black);
            }
        }

        let draw_secondary = self.secondary_every <= 1
            || self.frame.is_multiple_of(self.secondary_every)
            || self.last_secondary.is_none();
        self.frame += 1;
        let (preview, multiview) = if draw_secondary {
            let views = self.render_secondary(plan, &source);
            self.last_secondary = Some(views.clone());
            views
        } else {
            self.last_secondary
                .clone()
                .expect("drawn on an earlier frame")
        };

        self.program_pool.keep(&program);
        RenderedViews {
            program: VideoFrame {
                width: pw,
                height: ph,
                data: program,
            },
            preview,
            multiview,
        }
    }

    fn render_secondary(
        &mut self,
        plan: &Plan,
        source: &impl Fn(InputId) -> Sample,
    ) -> (VideoFrame, Option<VideoFrame>) {
        let (vw, vh) = self.config.preview;
        let mut preview = self.preview_pool.take(vw, vh);
        {
            let buf = Arc::get_mut(&mut preview).expect("pool hands out unique buffers");
            fill(buf, palette::INK);
            if let Some(layer) = plan.preview {
                match source(layer.input).frame() {
                    Some(frame) => {
                        draw_scaled(buf, vw, vh, Rect::full(vw, vh), frame, layer.crop, 1.0)
                    }
                    None => fill(buf, palette::SLATE),
                }
            }
        }

        let multiview = self.config.multiview.map(|(mw, mh)| {
            let mut out = self.multiview_pool.take(mw, mh);
            let buf = Arc::get_mut(&mut out).expect("pool hands out unique buffers");
            fill(buf, palette::INK);
            let cells = grid(plan.tiles.len(), mw, mh);
            for (tile, cell) in plan.tiles.iter().zip(cells) {
                let border = (cell.w / 80).max(2);
                let colour = match tile.state {
                    TileState::Live => palette::LIVE,
                    TileState::Next => palette::NEXT,
                    TileState::Idle => palette::IDLE,
                };
                fill_rect(buf, mw, cell, colour);
                let inner = cell.inset(border);
                match source(tile.input).frame() {
                    Some(frame) => draw_scaled(buf, mw, mh, inner, frame, tile.crop, 1.0),
                    None => fill_rect(buf, mw, inner, palette::SLATE),
                }
            }
            VideoFrame {
                width: mw,
                height: mh,
                data: out,
            }
        });

        self.preview_pool.keep(&preview);
        if let Some(view) = &multiview {
            self.multiview_pool.keep(&view.data);
        }
        (
            VideoFrame {
                width: vw,
                height: vh,
                data: preview,
            },
            multiview,
        )
    }
}

/// Keeps the last few output buffers and reuses one as soon as every reader
/// (NDI sender, UI) has let go of it, so steady state allocates nothing.
#[derive(Default)]
pub(crate) struct BufferPool {
    held: Vec<Arc<Vec<u8>>>,
}

impl BufferPool {
    // Program can be held by an output thread and by NDI at once.
    const SLOTS: usize = 4;

    pub(crate) fn take(&mut self, w: u32, h: u32) -> Arc<Vec<u8>> {
        let len = w as usize * h as usize * 4;
        if let Some(i) = self
            .held
            .iter_mut()
            .position(|b| b.len() == len && Arc::get_mut(b).is_some())
        {
            return self.held.swap_remove(i);
        }
        Arc::new(vec![0u8; len])
    }

    pub(crate) fn keep(&mut self, buffer: &Arc<Vec<u8>>) {
        self.held.push(buffer.clone());
        if self.held.len() > Self::SLOTS {
            self.held.remove(0);
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct Rect {
    pub x: u32,
    pub y: u32,
    pub w: u32,
    pub h: u32,
}

impl Rect {
    pub(crate) fn full(w: u32, h: u32) -> Self {
        Self { x: 0, y: 0, w, h }
    }

    pub(crate) fn inset(self, by: u32) -> Self {
        let by = by.min(self.w / 2).min(self.h / 2);
        Self {
            x: self.x + by,
            y: self.y + by,
            w: self.w - 2 * by,
            h: self.h - 2 * by,
        }
    }
}

/// 16:9 cells for `n` tiles, as square a grid as fits, centred in the frame.
pub(crate) fn grid(n: usize, w: u32, h: u32) -> Vec<Rect> {
    if n == 0 {
        return Vec::new();
    }
    let cols = (n as f32).sqrt().ceil() as u32;
    let rows = (n as u32).div_ceil(cols);
    let gap = (w / 160).max(2);
    let cell_w = (w - gap * (cols + 1)) / cols;
    let cell_h_fit = (h - gap * (rows + 1)) / rows;
    let (cw, ch) = if cell_w * 9 / 16 <= cell_h_fit {
        (cell_w, cell_w * 9 / 16)
    } else {
        (cell_h_fit * 16 / 9, cell_h_fit)
    };
    let used_w = cols * cw + (cols - 1) * gap;
    let used_h = rows * ch + (rows - 1) * gap;
    let ox = (w - used_w) / 2;
    let oy = (h - used_h) / 2;
    (0..n as u32)
        .map(|i| Rect {
            x: ox + (i % cols) * (cw + gap),
            y: oy + (i / cols) * (ch + gap),
            w: cw,
            h: ch,
        })
        .collect()
}

fn fill(buf: &mut [u8], bgra: [u8; 4]) {
    buf.par_chunks_mut(64 * 1024).for_each(|chunk| {
        for px in chunk.chunks_exact_mut(4) {
            px.copy_from_slice(&bgra);
        }
    });
}

fn fill_rect(buf: &mut [u8], frame_w: u32, rect: Rect, bgra: [u8; 4]) {
    let stride = frame_w as usize * 4;
    for row in rect.y..rect.y + rect.h {
        let start = row as usize * stride + rect.x as usize * 4;
        for px in buf[start..start + rect.w as usize * 4].chunks_exact_mut(4) {
            px.copy_from_slice(&bgra);
        }
    }
}

/// Multiplies colour by (1 - amount); alpha stays opaque.
fn darken(buf: &mut [u8], amount: f32) {
    let keep = ((1.0 - amount.clamp(0.0, 1.0)) * 256.0) as u32;
    buf.par_chunks_mut(64 * 1024).for_each(|chunk| {
        for px in chunk.chunks_exact_mut(4) {
            for c in &mut px[..3] {
                *c = ((*c as u32 * keep) >> 8) as u8;
            }
        }
    });
}

/// Source position and 8-bit weight for one output coordinate.
#[derive(Clone, Copy)]
struct Tap {
    i0: u32,
    i1: u32,
    f: u32,
}

fn taps(out_len: u32, src_len: u32, start: f32, span: f32) -> Vec<Tap> {
    let scale = span * src_len as f32 / out_len as f32;
    let origin = start * src_len as f32;
    let max = src_len - 1;
    (0..out_len)
        .map(|o| {
            let s = (origin + (o as f32 + 0.5) * scale - 0.5).clamp(0.0, max as f32);
            let i0 = s.floor() as u32;
            Tap {
                i0,
                i1: (i0 + 1).min(max),
                f: ((s - i0 as f32) * 256.0) as u32,
            }
        })
        .collect()
}

/// Bilinear-scales the `crop` of `src` into `dst_rect`, blending at `opacity`.
fn draw_scaled(
    dst: &mut [u8],
    dst_w: u32,
    _dst_h: u32,
    rect: Rect,
    src: &VideoFrame,
    crop: Crop,
    opacity: f32,
) {
    if rect.w == 0 || rect.h == 0 || opacity <= 0.0 {
        return;
    }
    let alpha = (opacity.clamp(0.0, 1.0) * 256.0) as u32;
    let xs = taps(rect.w, src.width, crop.x, crop.w);
    let ys = taps(rect.h, src.height, crop.y, crop.h);
    let src_stride = src.stride();
    let dst_stride = dst_w as usize * 4;
    let s = src.data.as_slice();
    let x_off = rect.x as usize * 4;
    let rows = &mut dst[rect.y as usize * dst_stride..(rect.y + rect.h) as usize * dst_stride];
    rows.par_chunks_mut(dst_stride)
        .zip(ys.par_iter())
        .for_each(|(row, ty)| {
            let r0 = &s[ty.i0 as usize * src_stride..][..src_stride];
            let r1 = &s[ty.i1 as usize * src_stride..][..src_stride];
            let fy = ty.f;
            let out = &mut row[x_off..x_off + rect.w as usize * 4];
            for (px, tx) in out.chunks_exact_mut(4).zip(&xs) {
                let a0 = tx.i0 as usize * 4;
                let a1 = tx.i1 as usize * 4;
                let fx = tx.f;
                for c in 0..3 {
                    let top = r0[a0 + c] as u32 * (256 - fx) + r0[a1 + c] as u32 * fx;
                    let bottom = r1[a0 + c] as u32 * (256 - fx) + r1[a1 + c] as u32 * fx;
                    let v = (top * (256 - fy) + bottom * fy) >> 16;
                    px[c] = if alpha >= 256 {
                        v as u8
                    } else {
                        ((px[c] as u32 * (256 - alpha) + v * alpha) >> 8) as u8
                    };
                }
                px[3] = 255;
            }
        });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::plan::{Layer, MultiviewTile};

    const A: InputId = InputId(1);
    const B: InputId = InputId(2);

    fn comp(multiview: bool) -> CpuCompositor {
        CpuCompositor::new(CpuCompositorConfig {
            program: (64, 36),
            preview: (32, 18),
            multiview: multiview.then_some((160, 90)),
        })
    }

    fn sources(id: InputId) -> Sample {
        match id {
            A => Sample::Fresh(Arc::new(VideoFrame::solid(16, 9, [200, 0, 0, 255]))),
            B => Sample::Fresh(Arc::new(VideoFrame::solid(16, 9, [0, 0, 200, 255]))),
            _ => Sample::Lost,
        }
    }

    fn layer(input: InputId, opacity: f32) -> Layer {
        Layer {
            input,
            opacity,
            crop: Crop::FULL,
        }
    }

    fn plan(program: Vec<Layer>, black: f32) -> Plan {
        Plan {
            program,
            black,
            preview: Some(layer(B, 1.0)),
            tiles: Vec::new(),
        }
    }

    #[test]
    fn program_shows_the_live_source() {
        let v = comp(false).render(&plan(vec![layer(A, 1.0)], 0.0), &sources);
        assert_eq!(v.program.pixel(10, 10), [200, 0, 0, 255]);
        assert_eq!(v.preview.pixel(5, 5), [0, 0, 200, 255]);
    }

    #[test]
    fn half_way_mix_blends_both() {
        let v = comp(false).render(&plan(vec![layer(A, 1.0), layer(B, 0.5)], 0.0), &sources);
        let [b, _, r, _] = v.program.pixel(30, 20);
        assert!(
            (95..=105).contains(&b) && (95..=105).contains(&r),
            "{b} {r}"
        );
    }

    #[test]
    fn fade_to_black_darkens_program_only() {
        let v = comp(false).render(&plan(vec![layer(A, 1.0)], 1.0), &sources);
        assert_eq!(v.program.pixel(10, 10), [0, 0, 0, 255]);
        assert_eq!(v.preview.pixel(5, 5), [0, 0, 200, 255]);
    }

    #[test]
    fn crop_zooms_into_the_source() {
        // Left half red, right half blue; cropping the right half fills blue.
        let mut data = vec![0u8; 16 * 9 * 4];
        for (i, px) in data.chunks_exact_mut(4).enumerate() {
            px.copy_from_slice(if i % 16 < 8 {
                &[0, 0, 255, 255]
            } else {
                &[255, 0, 0, 255]
            });
        }
        let split = Arc::new(VideoFrame::from_bgra(16, 9, data).unwrap());
        let src = move |_| Sample::Fresh(split.clone());
        let p = Plan {
            program: vec![Layer {
                input: A,
                opacity: 1.0,
                crop: Crop {
                    x: 0.5,
                    y: 0.0,
                    w: 0.5,
                    h: 1.0,
                },
            }],
            black: 0.0,
            preview: None,
            tiles: Vec::new(),
        };
        let v = comp(false).render(&p, &src);
        assert_eq!(v.program.pixel(10, 10), [255, 0, 0, 255]);
        assert_eq!(v.program.pixel(62, 30), [255, 0, 0, 255]);
    }

    #[test]
    fn multiview_marks_live_and_lost_inputs() {
        let p = Plan {
            program: vec![layer(A, 1.0)],
            black: 0.0,
            preview: None,
            tiles: vec![
                MultiviewTile {
                    input: A,
                    state: TileState::Live,
                    crop: Crop::FULL,
                },
                MultiviewTile {
                    input: InputId(9),
                    state: TileState::Idle,
                    crop: Crop::FULL,
                },
            ],
        };
        let v = comp(true).render(&p, &sources);
        let mv = v.multiview.unwrap();
        let cells = grid(2, 160, 90);
        assert_eq!(mv.pixel(cells[0].x, cells[0].y), palette::LIVE);
        let c = cells[1];
        assert_eq!(mv.pixel(c.x + c.w / 2, c.y + c.h / 2), palette::SLATE);
    }

    #[test]
    fn buffers_are_reused_once_released() {
        let mut c = comp(false);
        let p = plan(vec![layer(A, 1.0)], 0.0);
        let first = c.render(&p, &sources).program.data.as_ptr();
        // Drop the views; a few frames later the same allocation comes back.
        let mut seen = false;
        for _ in 0..6 {
            seen |= c.render(&p, &sources).program.data.as_ptr() == first;
        }
        assert!(seen);
    }

    #[test]
    fn above_30_fps_preview_and_multiview_are_drawn_every_other_frame() {
        let mut c = comp(true);
        c.set_rate(FrameRate::FPS_60);
        let p = plan(vec![layer(A, 1.0)], 0.0);
        let a = c.render(&p, &sources);
        let b = c.render(&p, &sources);
        let d = c.render(&p, &sources);
        assert!(Arc::ptr_eq(&a.preview.data, &b.preview.data), "held");
        assert!(!Arc::ptr_eq(&b.preview.data, &d.preview.data), "redrawn");
        assert!(
            !Arc::ptr_eq(&a.program.data, &b.program.data),
            "program every frame"
        );
        c.set_rate(FrameRate::FPS_30);
        let e = c.render(&p, &sources);
        let f = c.render(&p, &sources);
        assert!(!Arc::ptr_eq(&e.preview.data, &f.preview.data));
    }

    #[test]
    fn grid_fits_and_does_not_overlap() {
        for n in 1..=9 {
            let cells = grid(n, 1280, 720);
            assert_eq!(cells.len(), n);
            for c in &cells {
                assert!(c.x + c.w <= 1280 && c.y + c.h <= 720);
            }
            for (i, a) in cells.iter().enumerate() {
                for b in &cells[i + 1..] {
                    let apart = a.x + a.w <= b.x
                        || b.x + b.w <= a.x
                        || a.y + a.h <= b.y
                        || b.y + b.h <= a.y;
                    assert!(apart, "{n}: {a:?} {b:?}");
                }
            }
        }
    }
}

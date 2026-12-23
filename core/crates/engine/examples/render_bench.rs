//! Measures how long the CPU compositor takes per frame with four 1080p
//! sources, a running mix, a tracking crop and the multiview.
//!
//! cargo run --release -p zynko-engine --example render_bench
//! cargo run --release -p zynko-engine --features gpu --example render_bench -- --gpu

use std::collections::HashMap;
use std::sync::Arc;
use std::time::Instant;

use zynko_engine::compositor::CpuCompositorConfig;
use zynko_engine::{
    Command, Compositor, CpuCompositor, Crop, InputId, Plan, Sample, Switcher, testsrc,
};

fn main() {
    let inputs: Vec<InputId> = (1..=4).map(InputId).collect();
    let mut frames: HashMap<InputId, Arc<_>> = HashMap::new();
    let config = CpuCompositorConfig {
        program: (1920, 1080),
        preview: (960, 540),
        multiview: Some((1280, 720)),
    };
    let use_gpu = std::env::args().any(|a| a == "--gpu");
    let (mut compositor, name): (Box<dyn Compositor>, String) = if use_gpu {
        gpu(config)
    } else {
        (
            Box::new(CpuCompositor::new(config)),
            format!("CPU compositor ({} threads)", rayon::current_num_threads()),
        )
    };
    let mut switcher = Switcher::new();
    switcher.apply(Command::SetPreview(inputs[0]));
    switcher.apply(Command::Cut);
    switcher.apply(Command::SetPreview(inputs[1]));
    let crops = HashMap::from([(
        inputs[1],
        Crop {
            x: 0.3,
            y: 0.2,
            w: 0.45,
            h: 0.45,
        },
    )]);

    // Make the source frames first, so the timing is the compositor's alone.
    let source_frames: Vec<Vec<Arc<_>>> = (0..8u64)
        .map(|i| {
            (0..inputs.len())
                .map(|n| Arc::new(testsrc::pattern(1920, 1080, i, n as u32)))
                .collect()
        })
        .collect();
    let mut times = Vec::new();
    for i in 0..250u64 {
        // Every input sends a new frame every tick, as live cameras do.
        for (n, id) in inputs.iter().enumerate() {
            frames.insert(*id, source_frames[i as usize % 8][n].clone());
        }
        if i % 60 == 0 {
            switcher.apply(Command::Auto { frames: 30 });
        }
        let plan = Plan::build(&switcher, &inputs, &crops);
        let start = Instant::now();
        let views = compositor.render(&plan, &|id| {
            frames.get(&id).cloned().map_or(Sample::Lost, Sample::Fresh)
        });
        if i >= 10 {
            times.push(start.elapsed().as_secs_f64() * 1000.0); // after warm-up
        }
        drop(views);
        switcher.tick();
    }
    times.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let avg = times.iter().sum::<f64>() / times.len() as f64;
    let p99 = times[times.len() * 99 / 100];
    let max = times[times.len() - 1];
    println!(
        "{name}, 4 x 1080p in, Program 1080p + Preview + multiview: avg {avg:.1} ms, p99 {p99:.1} ms, max {max:.1} ms"
    );
    println!("Budget per frame: 33.3 ms at 30 fps, 20.0 ms at 50 fps, 16.7 ms at 60 fps");
}

#[cfg(feature = "gpu")]
fn gpu(config: CpuCompositorConfig) -> (Box<dyn Compositor>, String) {
    let g = zynko_engine::GpuCompositor::new(config).expect("a GPU adapter");
    let name = format!("GPU compositor on {}", g.adapter_name());
    (Box::new(g), name)
}

#[cfg(not(feature = "gpu"))]
fn gpu(_: CpuCompositorConfig) -> (Box<dyn Compositor>, String) {
    panic!("build with --features gpu to bench the GPU compositor");
}

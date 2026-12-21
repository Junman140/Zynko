//! Runs the person model on one raw BGRA image and prints the boxes.
//!
//! ffmpeg -i photo.jpg -f rawvideo -pix_fmt bgra photo.bgra
//! cargo run -p zynko-tracking --features onnx --example detect_image -- \
//!     yolox_nano.onnx photo.bgra <width> <height>

use zynko_tracking::detect::PersonDetector;
use zynko_tracking::yolox::YoloxDetector;

fn main() -> Result<(), String> {
    let args: Vec<String> = std::env::args().collect();
    if args.len() != 5 {
        return Err("usage: detect_image <model.onnx> <image.bgra> <width> <height>".into());
    }
    let width: u32 = args[3].parse().map_err(|_| "bad width")?;
    let height: u32 = args[4].parse().map_err(|_| "bad height")?;
    let data = std::fs::read(&args[2]).map_err(|e| e.to_string())?;
    let started = std::time::Instant::now();
    let mut detector = YoloxDetector::load(std::path::Path::new(&args[1]), 416)?;
    println!("model loaded in {:?}", started.elapsed());
    for run in 0..3 {
        let t = std::time::Instant::now();
        let people = detector.detect(&data, width, height)?;
        println!("run {run}: {} people in {:?}", people.len(), t.elapsed());
        if run == 2 {
            for p in people {
                println!(
                    "  person {:.2}  x {:.3} y {:.3} w {:.3} h {:.3}",
                    p.confidence, p.bbox.x, p.bbox.y, p.bbox.w, p.bbox.h
                );
            }
        }
    }
    Ok(())
}

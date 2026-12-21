//! YOLOX person detector running on the CPU with `tract` (pure Rust, no
//! native runtime to bundle). Enabled with the `onnx` feature.
//!
//! Model: YOLOX-nano (Apache 2.0, Megvii), 416x416 input, 80 COCO classes.

use std::path::Path;

use tract_onnx::prelude::*;

use crate::PersonDetection;
use crate::detect::{PersonDetector, decode_yolox_people, letterbox_bgra_to_bgr_chw};

type Plan = std::sync::Arc<TypedRunnableModel>;

pub struct YoloxDetector {
    plan: Plan,
    input_size: u32,
    num_classes: usize,
    pub min_score: f32,
    pub nms_iou: f32,
}

impl YoloxDetector {
    /// Loads and optimizes the model once; this takes a second or two.
    pub fn load(path: &Path, input_size: u32) -> Result<Self, String> {
        let size = input_size as usize;
        let plan = tract_onnx::onnx()
            .model_for_path(path)
            .and_then(|m| m.with_input_fact(0, f32::fact([1, 3, size, size]).into()))
            .and_then(|m| m.into_optimized())
            .and_then(|m| m.into_runnable())
            .map_err(|e| format!("Could not load the person model: {e}"))?;
        Ok(Self {
            plan,
            input_size,
            num_classes: 80,
            min_score: 0.35,
            nms_iou: 0.45,
        })
    }
}

impl PersonDetector for YoloxDetector {
    fn detect(
        &mut self,
        bgra: &[u8],
        width: u32,
        height: u32,
    ) -> Result<Vec<PersonDetection>, String> {
        let (input, letterbox) = letterbox_bgra_to_bgr_chw(bgra, width, height, self.input_size)?;
        let size = self.input_size as usize;
        let tensor = Tensor::from_shape(&[1, 3, size, size], &input)
            .map_err(|e| format!("Bad model input: {e}"))?;
        let outputs = self
            .plan
            .run(tvec!(tensor.into()))
            .map_err(|e| format!("Person model failed: {e}"))?;
        let view = outputs[0]
            .to_plain_array_view::<f32>()
            .map_err(|e| format!("Unexpected model output: {e}"))?;
        let flat: Vec<f32> = view.iter().copied().collect();
        decode_yolox_people(
            &flat,
            self.num_classes,
            letterbox,
            self.min_score,
            self.nms_iou,
        )
    }
}

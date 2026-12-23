//! Records the stream mix to a 32-bit float stereo WAV file, so a service
//! can be checked afterwards for clicks and levels.

use std::fs::File;
use std::io::{BufWriter, Seek, SeekFrom, Write};
use std::path::Path;

use crate::SAMPLE_RATE;
use crate::engine::AudioSink;

pub struct WavSink {
    file: BufWriter<File>,
    frames: u32,
}

impl WavSink {
    pub fn create(path: &Path) -> std::io::Result<Self> {
        let mut file = BufWriter::new(File::create(path)?);
        write_header(&mut file, 0)?;
        Ok(Self { file, frames: 0 })
    }

    fn finish(&mut self) -> std::io::Result<()> {
        self.file.flush()?;
        let f = self.file.get_mut();
        f.seek(SeekFrom::Start(0))?;
        write_header(f, self.frames)?;
        f.flush()
    }
}

fn write_header(w: &mut impl Write, frames: u32) -> std::io::Result<()> {
    let data = frames * 8;
    w.write_all(b"RIFF")?;
    w.write_all(&(36 + data).to_le_bytes())?;
    w.write_all(b"WAVEfmt ")?;
    w.write_all(&16u32.to_le_bytes())?;
    w.write_all(&3u16.to_le_bytes())?; // IEEE float
    w.write_all(&2u16.to_le_bytes())?;
    w.write_all(&SAMPLE_RATE.to_le_bytes())?;
    w.write_all(&(SAMPLE_RATE * 8).to_le_bytes())?;
    w.write_all(&8u16.to_le_bytes())?;
    w.write_all(&32u16.to_le_bytes())?;
    w.write_all(b"data")?;
    w.write_all(&data.to_le_bytes())
}

impl AudioSink for WavSink {
    fn send(&mut self, left: &[f32], right: &[f32]) {
        for (l, r) in left.iter().zip(right) {
            let _ = self.file.write_all(&l.to_le_bytes());
            let _ = self.file.write_all(&r.to_le_bytes());
        }
        self.frames += left.len() as u32;
    }
}

impl Drop for WavSink {
    fn drop(&mut self) {
        let _ = self.finish();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_a_readable_file() {
        let path = std::env::temp_dir().join(format!("zynko-wav-{}.wav", std::process::id()));
        {
            let mut w = WavSink::create(&path).unwrap();
            w.send(&[0.5; 480], &[-0.5; 480]);
        }
        let bytes = std::fs::read(&path).unwrap();
        std::fs::remove_file(&path).ok();
        assert_eq!(bytes.len(), 44 + 480 * 8);
        assert_eq!(&bytes[0..4], b"RIFF");
        assert_eq!(
            u32::from_le_bytes(bytes[40..44].try_into().unwrap()),
            480 * 8
        );
        assert_eq!(f32::from_le_bytes(bytes[44..48].try_into().unwrap()), 0.5);
    }
}

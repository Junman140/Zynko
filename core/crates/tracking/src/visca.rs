//! VISCA encoder for real PTZ cameras (PTZOptics, Sony, Lumens, many church
//! cameras). Turns the tracker's [`PtzCommand`] into byte packets; sending
//! them over TCP/UDP is the caller's job.

use crate::PtzCommand;

/// Highest VISCA pan speed (`0x18`) and tilt speed (`0x17`).
pub const MAX_PAN_SPEED: u8 = 0x18;
pub const MAX_TILT_SPEED: u8 = 0x17;
/// Typical optical zoom range for `CAM_Zoom Direct` (wide to tele).
pub const ZOOM_TELE_POSITION: u16 = 0x4000;

/// How the camera expects its packets.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ViscaTransport {
    /// Raw VISCA bytes (PTZOptics and most clones on TCP/UDP port 1259).
    Raw,
    /// Sony "VISCA over IP" with the 8-byte header (UDP port 52381).
    SonyIp,
}

/// Builds VISCA packets for one camera address (1 to 7).
#[derive(Debug, Clone)]
pub struct ViscaEncoder {
    address: u8,
    transport: ViscaTransport,
    sequence: u32,
}

impl ViscaEncoder {
    pub fn new(address: u8, transport: ViscaTransport) -> Self {
        Self {
            address: address.clamp(1, 7),
            transport,
            sequence: 0,
        }
    }

    fn head(&self) -> u8 {
        0x80 | self.address
    }

    /// Pan/tilt drive at a speed proportional to the command (0 stops that axis).
    pub fn pan_tilt(&mut self, command: PtzCommand) -> Vec<u8> {
        let pan_speed = scale_speed(command.pan, MAX_PAN_SPEED);
        let tilt_speed = scale_speed(command.tilt, MAX_TILT_SPEED);
        let pan_dir = match command.pan.signum() {
            -1 => 0x01, // left
            1 => 0x02,  // right
            _ => 0x03,  // stop
        };
        let tilt_dir = match command.tilt.signum() {
            1 => 0x01,  // up
            -1 => 0x02, // down
            _ => 0x03,  // stop
        };
        let body = vec![
            self.head(),
            0x01,
            0x06,
            0x01,
            pan_speed,
            tilt_speed,
            pan_dir,
            tilt_dir,
            0xFF,
        ];
        self.wrap(body)
    }

    /// Stops pan and tilt.
    pub fn stop(&mut self) -> Vec<u8> {
        self.pan_tilt(PtzCommand {
            pan: 0,
            tilt: 0,
            zoom: 0,
        })
    }

    /// Absolute zoom: `-100` is fully wide, `100` is [`ZOOM_TELE_POSITION`].
    pub fn zoom_direct(&mut self, zoom: i8) -> Vec<u8> {
        let fraction = (f32::from(zoom.clamp(-100, 100)) + 100.0) / 200.0;
        let position = (fraction * f32::from(ZOOM_TELE_POSITION)).round() as u16;
        let body = vec![
            self.head(),
            0x01,
            0x04,
            0x47,
            ((position >> 12) & 0x0F) as u8,
            ((position >> 8) & 0x0F) as u8,
            ((position >> 4) & 0x0F) as u8,
            (position & 0x0F) as u8,
            0xFF,
        ];
        self.wrap(body)
    }

    /// Recall a stored preset (0 to 127), e.g. a wide "safe" shot when tracking is lost.
    pub fn recall_preset(&mut self, preset: u8) -> Vec<u8> {
        let body = vec![self.head(), 0x01, 0x04, 0x3F, 0x02, preset.min(0x7F), 0xFF];
        self.wrap(body)
    }

    fn wrap(&mut self, body: Vec<u8>) -> Vec<u8> {
        match self.transport {
            ViscaTransport::Raw => body,
            ViscaTransport::SonyIp => {
                self.sequence = self.sequence.wrapping_add(1);
                let mut packet = Vec::with_capacity(8 + body.len());
                packet.extend_from_slice(&[0x01, 0x00]);
                packet.extend_from_slice(&(body.len() as u16).to_be_bytes());
                packet.extend_from_slice(&self.sequence.to_be_bytes());
                packet.extend_from_slice(&body);
                packet
            }
        }
    }
}

fn scale_speed(value: i8, max: u8) -> u8 {
    if value == 0 {
        return 0x01;
    }
    let magnitude = f32::from(value.unsigned_abs().min(100)) / 100.0;
    (1.0 + magnitude * f32::from(max - 1))
        .round()
        .clamp(1.0, f32::from(max)) as u8
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pan_right_tilt_up_at_full_speed() {
        let mut enc = ViscaEncoder::new(1, ViscaTransport::Raw);
        let packet = enc.pan_tilt(PtzCommand {
            pan: 100,
            tilt: 100,
            zoom: 0,
        });
        assert_eq!(
            packet,
            vec![0x81, 0x01, 0x06, 0x01, 0x18, 0x17, 0x02, 0x01, 0xFF]
        );
    }

    #[test]
    fn stop_and_left_down() {
        let mut enc = ViscaEncoder::new(2, ViscaTransport::Raw);
        assert_eq!(enc.stop()[6..8], [0x03, 0x03]);
        let packet = enc.pan_tilt(PtzCommand {
            pan: -50,
            tilt: -10,
            zoom: 0,
        });
        assert_eq!(packet[0], 0x82);
        assert_eq!(packet[6..8], [0x01, 0x02]);
        assert!(packet[4] > 1 && packet[4] < MAX_PAN_SPEED);
    }

    #[test]
    fn zoom_direct_maps_range_to_nibbles() {
        let mut enc = ViscaEncoder::new(1, ViscaTransport::Raw);
        assert_eq!(enc.zoom_direct(-100)[4..8], [0, 0, 0, 0]);
        assert_eq!(enc.zoom_direct(100)[4..8], [4, 0, 0, 0]);
    }

    #[test]
    fn sony_header_has_length_and_increasing_sequence() {
        let mut enc = ViscaEncoder::new(1, ViscaTransport::SonyIp);
        let a = enc.stop();
        let b = enc.recall_preset(3);
        assert_eq!(a[0..4], [0x01, 0x00, 0x00, 0x09]);
        assert_eq!(a[4..8], 1_u32.to_be_bytes());
        assert_eq!(b[4..8], 2_u32.to_be_bytes());
        assert_eq!(b[8..], [0x81, 0x01, 0x04, 0x3F, 0x02, 0x03, 0xFF]);
    }
}

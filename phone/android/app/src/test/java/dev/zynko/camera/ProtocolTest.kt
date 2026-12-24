package dev.zynko.camera

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ProtocolTest {
    @Test
    fun pairingCodeMatchesTheHub() {
        // Same vector as the hub's test (zynko-link messages.rs).
        assertEquals("757438", Protocol.pairingCode("AB12", "n1"))
    }

    @Test
    fun parsesHubMessages() {
        assertEquals(HubMsg.Tally(live = true, next = false), HubMsg.parse("""{"t":"tally","live":true,"next":false}"""))
        val w = HubMsg.parse(
            """{"t":"welcome","token":null,"camera":2,"hub_name":"Hub","srt_port":9702,"srt_passphrase":"abc","stream":{"width":1920,"height":1080,"fps":30,"bitrate_kbps":12000,"codec":"h264","key_frame_s":1}}"""
        ) as HubMsg.Welcome
        assertNull(w.token)
        assertEquals(9702, w.srtPort)
        assertEquals(30, w.stream.fps)
        assertNull(HubMsg.parse("""{"t":"something_new"}"""))
    }

    @Test
    fun voiceMatchesTheHub() {
        // Little-endian 16-bit in base64, as zynko-link's encode_voice.
        val s = shortArrayOf(1, -2, 300)
        assertEquals("AQD+/ywB", Protocol.encodeVoice(s))
        org.junit.Assert.assertArrayEquals(s, Protocol.decodeVoice("AQD+/ywB"))
        val v = HubMsg.parse("""{"t":"voice","seq":4,"pcm":"AQD+/ywB"}""") as HubMsg.Voice
        assertEquals(4L, v.seq)
        org.junit.Assert.assertArrayEquals(s, v.samples)
    }

    @Test
    fun parsesAStreamChange() {
        val m = HubMsg.parse(
            """{"t":"stream","stream":{"width":960,"height":540,"fps":30,"bitrate_kbps":4000,"codec":"h264","key_frame_s":1}}"""
        ) as HubMsg.Stream
        assertEquals(540, m.stream.height)
        assertEquals(4000, m.stream.bitrateKbps)
    }
}

package dev.zynko.camera_app

import org.junit.Assert.assertEquals
import org.junit.Test

class CameraNdiFormatSelectorTest {
    @Test
    fun filtersOversizedAndTooSmallFormatsAndRemovesDuplicates() {
        val selected = CameraNdiFormatSelector.select(
            formats = listOf(
                CameraNdiOutputFormat(3_840, 2_160),
                CameraNdiOutputFormat(320, 200),
                CameraNdiOutputFormat(1_280, 720),
                CameraNdiOutputFormat(1_280, 720),
            ),
            maxLongEdge = 1_920,
            swapsAxes = false,
        )

        assertEquals(listOf(CameraNdiOutputFormat(1_280, 720)), selected)
    }

    @Test
    fun prefersFormatsMatchingOrientedSixteenByNineAspectRatio() {
        val selected = CameraNdiFormatSelector.select(
            formats = listOf(
                CameraNdiOutputFormat(1_920, 1_000),
                CameraNdiOutputFormat(1_280, 720),
            ),
            maxLongEdge = 1_920,
            swapsAxes = false,
        )

        assertEquals(CameraNdiOutputFormat(1_280, 720), selected.first())
    }

    @Test
    fun portraitRotationUsesTheOrientedAspectRatio() {
        val formats = listOf(
            CameraNdiOutputFormat(1_920, 1_000),
            CameraNdiOutputFormat(1_080, 1_920),
        )

        val unrotated = CameraNdiFormatSelector.select(
            formats,
            maxLongEdge = 1_920,
            swapsAxes = false,
        )
        val rotated = CameraNdiFormatSelector.select(
            formats,
            maxLongEdge = 1_920,
            swapsAxes = true,
        )

        assertEquals(CameraNdiOutputFormat(1_920, 1_000), unrotated.first())
        assertEquals(CameraNdiOutputFormat(1_080, 1_920), rotated.first())
    }

    @Test
    fun prefersLongEdgeNearestThePreferredNdiResolutionAfterAspectMatch() {
        val selected = CameraNdiFormatSelector.select(
            formats = listOf(
                CameraNdiOutputFormat(1_280, 720),
                CameraNdiOutputFormat(1_920, 1_080),
                CameraNdiOutputFormat(640, 360),
            ),
            maxLongEdge = 1_920,
            swapsAxes = false,
        )

        assertEquals(
            listOf(
                CameraNdiOutputFormat(1_920, 1_080),
                CameraNdiOutputFormat(1_280, 720),
                CameraNdiOutputFormat(640, 360),
            ),
            selected,
        )
    }
}

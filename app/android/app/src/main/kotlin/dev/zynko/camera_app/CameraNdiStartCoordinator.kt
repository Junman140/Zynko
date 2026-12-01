package dev.zynko.camera_app

/** Starts the native sender and camera output as one operation, rolling back on setup failure. */
internal class CameraNdiStartCoordinator(
    private val startSender: (String?, String?) -> Map<String, Any>,
    private val configureVideo: suspend () -> Unit,
    private val stopSender: () -> Unit,
    private val readStatus: () -> Map<String, Any>,
) {
    suspend fun start(name: String?, mode: String?): Map<String, Any> {
        val initialStatus = startSender(name, mode)
        if (initialStatus["running"] == true) {
            try {
                configureVideo()
            } catch (error: Exception) {
                try {
                    stopSender()
                } catch (cleanupError: Exception) {
                    error.addSuppressed(cleanupError)
                }
                throw error
            }
        }
        return readStatus()
    }
}

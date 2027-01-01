package com.nictune.nictune

import android.util.Log

/**
 * Small bridge that lets the app synchronously clean up the media session from
 * the activity lifecycle.
 *
 * When playback is paused, the audio service is no longer foreground, so
 * Android may kill the process as soon as the task is removed from recents.
 * That can happen before the Dart `onTaskRemoved` callback finishes, leaving a
 * stale media notification behind. Calling this from `Activity.onDestroy`
 * deactivates the media session and cancels the notification synchronously,
 * before the process goes away, while leaving the service itself alive so the
 * Dart handler can still complete its ordered teardown.
 */
object NictuneAudioServiceBridge {
    private const val TAG = "NictuneLifecycle"
    private const val AUDIO_SERVICE_CLASS = "com.ryanheise.audioservice.AudioService"

    @JvmStatic
    fun deactivateSessionIfRunning(): Boolean {
        return try {
            // audio_service keeps its instance in a package-private static field
            // that is not part of the plugin's public Kotlin API, so reflection
            // is the least invasive way to reach it. This project pins
            // audio_service 0.18.19, which provides this field and method.
            val serviceClass = Class.forName(AUDIO_SERVICE_CLASS)
            val instanceField = serviceClass.getDeclaredField("instance")
            instanceField.isAccessible = true
            val service = instanceField.get(null) ?: return false

            // Deactivates the MediaSession and cancels the media notification
            // without stopping the service, so Dart's final state updates do
            // not race with the service being destroyed.
            val deactivate = serviceClass.getDeclaredMethod("deactivateMediaSession")
            deactivate.isAccessible = true
            deactivate.invoke(service)
            true
        } catch (error: Throwable) {
            Log.w(TAG, "Failed to deactivate the audio session", error)
            false
        }
    }
}

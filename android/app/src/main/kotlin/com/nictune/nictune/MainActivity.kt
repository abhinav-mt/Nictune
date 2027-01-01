package com.nictune.nictune

import com.ryanheise.audioservice.AudioServiceActivity

class MainActivity : AudioServiceActivity() {
    override fun onDestroy() {
        // The activity is destroyed when the task is swiped away from recents or
        // the app is exited. Deactivate the media session and cancel the
        // notification synchronously, before Android can kill the process. The
        // Dart onTaskRemoved callback alone races with that kill while playback
        // is paused, which would leave a stale notification behind.
        //
        // `isFinishing` is true for task removal and back navigation, but false
        // when the system reclaims the activity while the app is backgrounded,
        // so background playback keeps working in that case.
        if (isFinishing && !isChangingConfigurations) {
            NictuneAudioServiceBridge.deactivateSessionIfRunning()
        }
        super.onDestroy()
    }
}

# Nictune release keep rules.

# NictuneAudioServiceBridge reaches AudioService.instance and
# deactivateMediaSession reflectively, and MainActivity is a manifest entry.
-keep class com.nictune.nictune.** { *; }

# audio_service runs from the manifest service/receiver and talks to Dart over
# method channels. Keep its classes and members intact.
-keep class com.ryanheise.audioservice.** { *; }

# just_audio drives ExoPlayer from the plugin registered with the engine.
-keep class com.ryanheise.just_audio.** { *; }

# audio_session configures Android audio focus through its plugin class.
-keep class com.ryanheise.audio_session.** { *; }

# Flutter loads the generated plugin registrant by name.
-keep class io.flutter.plugins.** { *; }

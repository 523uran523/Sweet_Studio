# ProGuard rules for Flutter release builds

# Keep Flutter entry point
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep sqflite, path_provider, shared_preferences native bridges
-keep class com.tekartin.sqflite.** { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# Keep file_picker, image_picker, share_plus, open_filex, flutter_local_notifications
-keep class com.theartofcode.ossy.filepicker.** { *; }
-keep class com.theartofcode.ossy.imagepicker.** { *; }
-keep class io.flutter.plugins.share_plus.** { *; }
-keep class io.flutter.plugins.open_filex.** { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Keep Kotlin metadata
-dontwarn org.jetbrains.annotations.**

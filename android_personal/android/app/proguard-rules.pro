# ProGuard rules for Flutter release builds

# Keep Flutter entry point
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep sqflite, path_provider, shared_preferences native bridges
-keep class com.tekartik.sqflite.SqflitePlugin { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# Keep file_picker, image_picker, share_plus, open_filex, flutter_local_notifications
-keep class com.mr.flutter.plugin.filepicker.FilePickerPlugin { *; }
-keep class io.flutter.plugins.imagepicker.ImagePickerPlugin { *; }
-keep class dev.fluttercommunity.plus.share.SharePlusPlugin { *; }
-keep class com.crazecoder.openfile.OpenFilePlugin { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }

# Keep Kotlin metadata
-dontwarn org.jetbrains.annotations.**

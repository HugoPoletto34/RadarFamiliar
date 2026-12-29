package br.com.radarfamiliar

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, SharingLocationChannel.NAME)
            .setMethodCallHandler(SharingLocationChannel(this))
        MethodChannel(messenger, CommuteChannel.NAME)
            .setMethodCallHandler(CommuteChannel(this))
    }
}

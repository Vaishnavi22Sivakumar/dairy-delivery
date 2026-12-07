package com.dairydemo.dairy_app

import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Monotonic clock (ms since boot, including deep sleep). Changing the
        // phone's date/time in Settings does not affect it, so the server can
        // trust "this tap happened N ms ago" more than the phone's wall clock.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dairy/clock").setMethodCallHandler { call, result ->
            if (call.method == "elapsedRealtime") result.success(SystemClock.elapsedRealtime())
            else result.notImplemented()
        }
    }
}

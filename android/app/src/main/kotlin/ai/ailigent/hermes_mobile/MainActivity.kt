package ai.ailigent.hermes_mobile

import android.os.Build
import android.os.Bundle
import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun provideFlutterEngine(context: android.content.Context): io.flutter.embedding.engine.FlutterEngine =
        (application as HermesApplication).getEngine()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // In-app updater (About page): hand a downloaded APK to the system
        // installer through the FileProvider grant.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app/updater")
            .setMethodCallHandler { call, result ->
                if (call.method == "installApk") {
                    try {
                        installApk(call.argument<String>("path")!!)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("install_failed", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun installApk(path: String) {
        val file = java.io.File(path)
        if (!file.exists()) throw IllegalArgumentException("安装包不存在")
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestPeakRefreshRate()
    }

    override fun onResume() {
        super.onResume()
        // Some OEM skins (ColorOS) reset the window mode when the app returns.
        requestPeakRefreshRate()
    }

    /**
     * Ask for the display's fastest mode at the current resolution (120 Hz on
     * most current phones). Without this the window reports no preference and
     * the system is free to run the app at 60 or 90 Hz. The system can still
     * lower it (battery saver, thermal), which is the right behaviour.
     */
    private fun requestPeakRefreshRate() {
        val display = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) display
        else @Suppress("DEPRECATION") windowManager.defaultDisplay
        display ?: return
        val current = display.mode
        val best = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        val attrs = window.attributes
        if (attrs.preferredDisplayModeId == best.modeId) return
        attrs.preferredDisplayModeId = best.modeId
        window.attributes = attrs
    }
}

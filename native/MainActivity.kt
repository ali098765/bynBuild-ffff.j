package com.dubbing.dubbing_app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var permRes: MethodChannel.Result? = null
    private var exportText = ""

    private fun permState(): Map<String, Any> = mapOf(
        "mic" to (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED),
        "overlay" to Settings.canDrawOverlays(this)
    )

    private fun startDub(src: String, rc: Int, data: Intent?) {
        val i = Intent(this, DubService::class.java).setAction(DubService.A_START).putExtra("source", src)
        if (data != null) i.putExtra("rc", rc).putExtra("data", data)
        startForegroundService(i)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val st = Store(this)
        val bm = flutterEngine.dartExecutor.binaryMessenger

        EventChannel(bm, "dub/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(args: Any?, sink: EventChannel.EventSink?) { Bridge.sink = sink }
            override fun onCancel(args: Any?) { Bridge.sink = null }
        })

        MethodChannel(bm, "dub/native").setMethodCallHandler { call, res ->
            when (call.method) {
                "getAll" -> res.success(mapOf(
                    "settings" to st.get("settings", "{}"), "profiles" to st.get("profiles", "[]"),
                    "apiKey" to st.get("apiKey"), "model" to st.get("model")))
                "save" -> {
                    st.put(call.argument<String>("key") ?: "", call.argument<String>("value") ?: "")
                    if (call.argument<String>("key") == "settings") DubService.instance?.reload()
                    res.success(true)
                }
                "perms" -> {
                    val need = mutableListOf<String>()
                    if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED)
                        need.add(Manifest.permission.RECORD_AUDIO)
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
                        need.add(Manifest.permission.POST_NOTIFICATIONS)
                    if (need.isEmpty()) res.success(permState())
                    else { permRes = res; requestPermissions(need.toTypedArray(), 77) }
                }
                "overlaySettings" -> {
                    startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
                    res.success(true)
                }
                "start" -> {
                    if (DubService.instance != null) { res.success("already"); return@setMethodCallHandler }
                    val src = call.argument<String>("source") ?: "system"
                    if (src == "mic") { startDub("mic", 0, null); res.success("ok") }
                    else {
                        pending = res
                        val mpm = getSystemService(MediaProjectionManager::class.java)
                        @Suppress("DEPRECATION")
                        startActivityForResult(mpm.createScreenCaptureIntent(), 55)
                    }
                }
                "stop" -> {
                    startService(Intent(this, DubService::class.java).setAction(DubService.A_STOP))
                    res.success(true)
                }
                "ctl" -> {
                    DubService.instance?.control(call.argument<String>("a") ?: "", call.argument<Any>("v"))
                    res.success(true)
                }
                "status" -> res.success(DubService.instance?.status() ?: DubService.idleStatus())
                "getLog" -> res.success(st.get("log", "[]"))
                "clearLog" -> { st.put("log", "[]"); res.success(true) }
                "trimLog" -> { st.trim(call.argument<Int>("max") ?: 200); res.success(true) }
                "share" -> {
                    val i = Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                    startActivity(Intent.createChooser(i, "مشاركة السجل"))
                    res.success(true)
                }
                "export" -> {
                    exportText = call.argument<String>("text") ?: ""
                    pending = res
                    val i = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("text/plain").putExtra(Intent.EXTRA_TITLE, "dubbing_log.txt")
                    @Suppress("DEPRECATION")
                    startActivityForResult(i, 56)
                }
                else -> res.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 77) { permRes?.success(permState()); permRes = null }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val r = pending
        if (requestCode == 55) {
            pending = null
            if (resultCode == Activity.RESULT_OK && data != null) { startDub("system", resultCode, data); r?.success("ok") }
            else r?.error("PROJECTION_DENIED", "رُفض إذن التقاط صوت النظام", null)
        } else if (requestCode == 56) {
            pending = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                try {
                    contentResolver.openOutputStream(uri)?.use { it.write(exportText.toByteArray(Charsets.UTF_8)) }
                    r?.success(true)
                } catch (e: Exception) { r?.error("EXPORT_FAILED", e.message, null) }
            } else r?.success(false)
        }
    }
}

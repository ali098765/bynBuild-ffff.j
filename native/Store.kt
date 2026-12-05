package com.dubbing.dubbing_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import org.json.JSONArray
import org.json.JSONObject

class Store(ctx: Context) {
    private val p = ctx.applicationContext.getSharedPreferences("dub", Context.MODE_PRIVATE)

    fun get(k: String, d: String = ""): String = p.getString(k, d) ?: d
    fun put(k: String, v: String) { p.edit().putString(k, v).apply() }

    fun settings(): JSONObject = try { JSONObject(get("settings", "{}")) } catch (e: Exception) { JSONObject() }
    fun log(): JSONArray = try { JSONArray(get("log", "[]")) } catch (e: Exception) { JSONArray() }

    fun addLog(e: JSONObject, max: Int) {
        synchronized(LOCK) {
            val a = log()
            a.put(e)
            while (a.length() > max) a.remove(0)
            put("log", a.toString())
        }
    }

    fun trim(max: Int) {
        synchronized(LOCK) {
            val a = log()
            if (a.length() > max) {
                while (a.length() > max) a.remove(0)
                put("log", a.toString())
            }
        }
    }

    companion object { private val LOCK = Any() }
}

object Bridge {
    @Volatile var sink: EventChannel.EventSink? = null
    private val h = Handler(Looper.getMainLooper())
    fun emit(m: Map<String, Any?>) {
        h.post { try { sink?.success(m) } catch (_: Exception) {} }
    }
}

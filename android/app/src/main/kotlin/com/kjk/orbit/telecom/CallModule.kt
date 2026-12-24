package com.kjk.orbit.telecom

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import com.kjk.orbit.bridge.NativeResult
import org.json.JSONObject

class CallModule(private val context: Context) {
    private val prefs = context.getSharedPreferences("calls", Context.MODE_PRIVATE)

    private fun has(p: String) = context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    fun status() = NativeResult(ok = true, data = mapOf(
        "answer_permission" to has(Manifest.permission.ANSWER_PHONE_CALLS).toString(),
        "state_permission" to has(Manifest.permission.READ_PHONE_STATE).toString(),
        "log_permission" to has(Manifest.permission.READ_CALL_LOG).toString(),
        "last_number" to (prefs.getString("last_number", "") ?: ""),
        "last_action" to (prefs.getString("last_action", "") ?: ""),
        "policy" to CallPolicy.load(context).toJson().toString(),
    ))

    fun setPolicy(json: String): NativeResult = try {
        CallPolicy.save(context, CallPolicy.fromJson(JSONObject(json)))
        prefs.edit().putBoolean("acted", false).apply()
        NativeResult(ok = true, data = emptyMap())
    } catch (e: Exception) { NativeResult(ok = false, errorCode = "invalid_policy", message = e.message, data = emptyMap()) }
}

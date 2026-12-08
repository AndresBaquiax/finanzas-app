package com.personal.finanzas.finanzas_app

import android.content.Context
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject

object PaymentDetectorStore {
    private const val PREFS_NAME = "finanzas_native_payment_detector"
    private const val KEY_QUEUE = "pending_payment_events_v1"
    private const val KEY_SEEN_SIGNATURES = "seen_payment_signatures_v1"
    private const val MAX_QUEUE_SIZE = 50
    private const val MAX_SEEN_SIZE = 80

    private val mainHandler = Handler(Looper.getMainLooper())
    var liveListener: ((Map<String, Any?>) -> Boolean)? = null
    var isActivityResumed: Boolean = false

    private var lastSignature: String = ""
    private var lastTimestamp: Long = 0L

    private val paymentKeywords = listOf(
        "consumo",
        "compra",
        "pagaste",
        "pagado",
        "pago realizado",
        "pago con",
        "se pago",
        "se pagó",
        "cargo",
        "debito",
        "débito",
        "transaccion",
        "transacción",
        "aprobada",
        "aprobado",
        "autorizada",
        "autorizado",
        "autorizacion",
        "autorización",
        "monto:",
        "monto ",
        "localidad:",
        "comercio:",
        "establecimiento:",
        "google wallet",
        "g pay",
        "google pay",
        "billetera",
        "gtq",
        "usd",
        "quetzales",
        "dolares",
        "dólares",
        "visa",
        "mastercard",
        "amex",
        "••••",
        "****"
    )

    private val walletPackages = setOf(
        "com.google.android.apps.walletnfcrel",
        "com.google.commerce.tapandpay.android.card.app",
        "com.google.android.apps.nbu.paisa.user"
    )

    private val currencyAmountRegex = Regex(
        """(?i)(\bgtq\b|\busd\b|us\$|q\.?\s*\d|\$\.?\s*\d|¤\.?\s*\d|\bmonto\s*:?\s*[q$¤.]*\s*\d)""",
    )

    private val cardMaskOrNetworkRegex = Regex(
        """(?i)([•*xX#]{2,4}\s*\d{3,4}|\b(visa|mastercard|amex|credylink|tarjeta|cuenta)\b\s*[^\n]{0,20}\d{4})"""
    )

    fun isWalletNotification(
        packageName: String,
        channelId: String,
        title: String,
        body: String,
        subText: String
    ): Boolean {
        val pkg = packageName.lowercase()
        if (walletPackages.contains(pkg) || pkg.contains("wallet") || pkg.contains("tapandpay")) {
            return true
        }
        val ch = channelId.lowercase()
        if (ch.contains("tapandpay") || ch.contains("wallet") || ch.contains("googlepay")) {
            return true
        }
        val combined = "$title $body $subText".lowercase()
        if (combined.contains("google wallet") ||
            combined.contains("billetera de google") ||
            combined.contains("billetera") ||
            combined.contains("g pay") ||
            combined.contains("google pay")
        ) {
            return true
        }
        if (pkg == "com.google.android.gms" &&
            currencyAmountRegex.containsMatchIn(combined) &&
            cardMaskOrNetworkRegex.containsMatchIn(combined)
        ) {
            return true
        }
        return false
    }

    fun looksLikePayment(
        packageName: String,
        title: String,
        body: String,
        channelId: String = "",
        subText: String = ""
    ): Boolean {
        val combined = "$title $body $subText".lowercase()
        val hasDigits = combined.any { it.isDigit() }
        if (!hasDigits) return false

        // Ignore verification codes / OTPs
        if (combined.contains("codigo de verificacion") ||
            combined.contains("código de verificación") ||
            combined.contains("codigo de seguridad") ||
            combined.contains("código de seguridad") ||
            combined.contains("otp") ||
            combined.contains("token de seguridad") ||
            combined.contains("clave temporal")
        ) {
            return false
        }

        val hasCurrencyOrAmount = currencyAmountRegex.containsMatchIn(combined)

        if (isWalletNotification(packageName, channelId, title, body, subText)) {
            return hasCurrencyOrAmount || cardMaskOrNetworkRegex.containsMatchIn(combined)
        }

        val hasKeyword = paymentKeywords.any { combined.contains(it) }
        return hasCurrencyOrAmount && hasKeyword
    }

    @Synchronized
    fun recordOrDispatch(
        context: Context,
        source: String,
        packageName: String,
        title: String,
        body: String,
        timestamp: Long = System.currentTimeMillis()
    ) {
        val cleanTitle = title.trim()
        val cleanBody = deduplicateLines(body.trim())
        if (cleanTitle.isEmpty() && cleanBody.isEmpty()) return

        val contentSignature = "${cleanTitle.lowercase()}|${cleanBody.lowercase()}"
        val now = System.currentTimeMillis()
        if (contentSignature == lastSignature && (now - lastTimestamp) < 15000L) {
            return
        }

        val appContext = context.applicationContext
        if (wasRecentlySeen(appContext, contentSignature, timestamp)) {
            return
        }

        lastSignature = contentSignature
        lastTimestamp = now
        markSeen(appContext, contentSignature, timestamp)

        val eventId = "det_${timestamp}_${contentSignature.hashCode().toUInt()}"
        val map = mapOf<String, Any?>(
            "id" to eventId,
            "source" to source,
            "packageName" to packageName,
            "title" to cleanTitle,
            "body" to cleanBody,
            "timestamp" to timestamp
        )

        // Always persist to queue first so background/paused engines never lose events
        enqueueToPrefs(appContext, map)

        if (isActivityResumed && liveListener != null) {
            mainHandler.post {
                try {
                    val handled = liveListener?.invoke(map) ?: false
                    if (handled) {
                        removeByIdFromPrefs(appContext, eventId)
                    }
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun deduplicateLines(text: String): String {
        val lines = text.lines().map { it.trim() }.filter { it.isNotEmpty() }
        if (lines.size <= 1) return text.trim()
        val unique = mutableListOf<String>()
        for (line in lines) {
            if (!unique.contains(line)) {
                unique.add(line)
            }
        }
        return unique.joinToString("\n")
    }

    @Synchronized
    private fun wasRecentlySeen(context: Context, contentSignature: String, timestamp: Long): Boolean {
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_SEEN_SIGNATURES, "[]") ?: "[]"
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                val sig = obj.optString("sig")
                val ts = obj.optLong("ts", 0L)
                if (sig == contentSignature && kotlin.math.abs(timestamp - ts) < 60000L) {
                    return true
                }
            }
        } catch (_: Exception) {
        }
        return false
    }

    @Synchronized
    private fun markSeen(context: Context, contentSignature: String, timestamp: Long) {
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_SEEN_SIGNATURES, "[]") ?: "[]"
            val arr = JSONArray(raw)
            val obj = JSONObject().apply {
                put("sig", contentSignature)
                put("ts", timestamp)
            }
            arr.put(obj)
            val trimmed = JSONArray()
            val start = if (arr.length() > MAX_SEEN_SIZE) arr.length() - MAX_SEEN_SIZE else 0
            for (i in start until arr.length()) {
                trimmed.put(arr.getJSONObject(i))
            }
            prefs.edit().putString(KEY_SEEN_SIGNATURES, trimmed.toString()).apply()
        } catch (_: Exception) {
        }
    }

    @Synchronized
    private fun enqueueToPrefs(context: Context, map: Map<String, Any?>) {
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_QUEUE, "[]") ?: "[]"
            val arr = JSONArray(raw)
            val newId = map["id"]?.toString() ?: ""
            for (i in 0 until arr.length()) {
                if (arr.getJSONObject(i).optString("id") == newId) {
                    return
                }
            }

            val obj = JSONObject()
            for ((k, v) in map) {
                obj.put(k, v)
            }
            arr.put(obj)

            val trimmed = JSONArray()
            val start = if (arr.length() > MAX_QUEUE_SIZE) arr.length() - MAX_QUEUE_SIZE else 0
            for (i in start until arr.length()) {
                trimmed.put(arr.getJSONObject(i))
            }
            prefs.edit().putString(KEY_QUEUE, trimmed.toString()).apply()
        } catch (_: Exception) {
        }
    }

    @Synchronized
    private fun removeByIdFromPrefs(context: Context, id: String) {
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_QUEUE, "[]") ?: "[]"
            val arr = JSONArray(raw)
            val updated = JSONArray()
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                if (obj.optString("id") != id) {
                    updated.put(obj)
                }
            }
            prefs.edit().putString(KEY_QUEUE, updated.toString()).apply()
        } catch (_: Exception) {
        }
    }

    @Synchronized
    fun consumeQueuedEvents(context: Context): List<Map<String, Any?>> {
        val result = mutableListOf<Map<String, Any?>>()
        try {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val raw = prefs.getString(KEY_QUEUE, "[]") ?: "[]"
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                result.add(
                    mapOf(
                        "id" to obj.optString("id"),
                        "source" to obj.optString("source"),
                        "packageName" to obj.optString("packageName"),
                        "title" to obj.optString("title"),
                        "body" to obj.optString("body"),
                        "timestamp" to obj.optLong("timestamp", System.currentTimeMillis())
                    )
                )
            }
            prefs.edit().remove(KEY_QUEUE).apply()
        } catch (_: Exception) {
        }
        return result
    }
}

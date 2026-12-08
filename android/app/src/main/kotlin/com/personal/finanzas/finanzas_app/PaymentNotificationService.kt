package com.personal.finanzas.finanzas_app

import android.app.Notification
import android.os.Build
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

class PaymentNotificationService : NotificationListenerService() {
    companion object {
        @Volatile
        var instance: PaymentNotificationService? = null
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        scanActiveNotifications()
    }

    override fun onListenerDisconnected() {
        if (instance === this) {
            instance = null
        }
        super.onListenerDisconnected()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        processStatusBarNotification(sbn)
    }

    fun scanActiveNotifications() {
        try {
            val activeList = activeNotifications ?: return
            for (sbn in activeList) {
                processStatusBarNotification(sbn)
            }
        } catch (_: Exception) {
        }
    }

    private fun processStatusBarNotification(sbn: StatusBarNotification?) {
        if (sbn == null || sbn.isOngoing) return
        val pkg = sbn.packageName ?: return
        if (pkg == applicationContext.packageName) return

        val notification = sbn.notification ?: return
        // Skip group summary headers to avoid duplicate processing
        if ((notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val extras = notification.extras ?: return
        val channelId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notification.channelId ?: ""
        } else {
            ""
        }

        val title = (
            extras.getCharSequence(Notification.EXTRA_TITLE_BIG)
                ?: extras.getCharSequence(Notification.EXTRA_TITLE)
                ?: ""
            ).toString().trim()

        val subText = (
            extras.getCharSequence(Notification.EXTRA_SUB_TEXT)
                ?: extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT)
                ?: ""
            ).toString().trim()

        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()?.trim() ?: ""
        val bigText = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()?.trim() ?: ""

        // Extract latest message from MessagingStyle (e.g., Google Messages / SMS apps)
        var messagingText = ""
        try {
            @Suppress("DEPRECATION")
            val messagesParcelables = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
            if (!messagesParcelables.isNullOrEmpty()) {
                val lastItem = messagesParcelables.last()
                if (lastItem is Bundle) {
                    messagingText = lastItem.getCharSequence("text")?.toString()?.trim() ?: ""
                }
            }
        } catch (_: Exception) {
        }

        // Extract lines if EXTRA_TEXT_LINES is used
        var linesText = ""
        try {
            val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            if (!lines.isNullOrEmpty()) {
                linesText = lines.last()?.toString()?.trim() ?: ""
            }
        } catch (_: Exception) {
        }

        val body = when {
            messagingText.isNotEmpty() -> messagingText
            bigText.length > text.length -> bigText
            text.isNotEmpty() -> text
            linesText.isNotEmpty() -> linesText
            else -> notification.tickerText?.toString()?.trim() ?: ""
        }

        if (title.isEmpty() && body.isEmpty()) return

        if (!PaymentDetectorStore.looksLikePayment(pkg, title, body, channelId, subText)) {
            return
        }

        val isWallet = PaymentDetectorStore.isWalletNotification(
            packageName = pkg,
            channelId = channelId,
            title = title,
            body = body,
            subText = subText
        )

        val isSmsApp = pkg.contains("messaging") || pkg.contains("mms") || pkg.contains("sms")
        val source = when {
            isWallet -> "google_wallet"
            isSmsApp -> "bank_sms"
            else -> "bank_notification"
        }

        PaymentDetectorStore.recordOrDispatch(
            context = applicationContext,
            source = source,
            packageName = pkg,
            title = title,
            body = body,
            timestamp = sbn.postTime
        )
    }
}

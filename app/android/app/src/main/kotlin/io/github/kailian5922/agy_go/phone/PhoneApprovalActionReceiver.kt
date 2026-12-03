package io.github.kailian5922.agy_go.phone

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Handles inline "允许" / "拒绝" actions directly from background heads-up SafetyGate
 * notifications so the user can approve or reject real-screen actions without switching away
 * from the foreground app (e.g. Bilibili).
 */
class PhoneApprovalActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        val id = intent.getStringExtra(EXTRA_APPROVAL_ID)?.takeIf { it.isNotBlank() } ?: return
        val approved = when (action) {
            ACTION_APPROVE -> true
            ACTION_DENY -> false
            else -> return
        }
        val notifId = intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0)
        if (notifId != 0) {
            runCatching {
                context.getSystemService(NotificationManager::class.java)?.cancel(notifId)
            }
        }
        PhoneController.get(context.applicationContext).resolveApproval(id, approved)
    }

    companion object {
        const val ACTION_APPROVE = "io.github.kailian5922.agy_go.phone.ACTION_APPROVE"
        const val ACTION_DENY = "io.github.kailian5922.agy_go.phone.ACTION_DENY"
        const val EXTRA_APPROVAL_ID = "approval_id"
        const val EXTRA_NOTIFICATION_ID = "notification_id"
    }
}

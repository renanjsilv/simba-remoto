package com.simba.simba_remoto

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/**
 * Mantém a sessão viva com o app minimizado: serviço em primeiro plano (o Android não
 * congela o processo), Wi-Fi em modo de baixa latência e CPU acordada enquanto conectado.
 */
class ServicoConexao : Service() {
    private var wifi: WifiManager.WifiLock? = null
    private var cpu: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val pc = intent?.getStringExtra("pc") ?: "PC"
        val gerente = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            gerente.createNotificationChannel(
                NotificationChannel("conexao", "Conexão remota", NotificationManager.IMPORTANCE_LOW))
        }
        val abrir = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "conexao") else Notification.Builder(this)
        val n = b.setContentTitle("Conectado a $pc")
            .setContentText("Simba Remoto continua conectado em segundo plano")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentIntent(abrir)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(1, n)
        }
        if (wifi == null) {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val modo = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                       else @Suppress("DEPRECATION") WifiManager.WIFI_MODE_FULL_HIGH_PERF
            wifi = wm.createWifiLock(modo, "simba-remoto:wifi").apply { setReferenceCounted(false); acquire() }
        }
        if (cpu == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            cpu = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "simba-remoto:cpu").apply {
                setReferenceCounted(false); acquire(4 * 60 * 60 * 1000L)
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        wifi?.let { if (it.isHeld) it.release() }
        cpu?.let { if (it.isHeld) it.release() }
        super.onDestroy()
    }
}

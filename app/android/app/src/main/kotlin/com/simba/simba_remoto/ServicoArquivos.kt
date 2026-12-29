package com.simba.simba_remoto

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log
import java.io.File

/** Deixa o celular aparecer para os outros aparelhos com o app fechado (o Android exige a notificação fixa). */
class ServicoArquivos : Service() {
    private var rede: RedeArquivos? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val g = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            g.createNotificationChannel(NotificationChannel("arquivos", "Arquivos na rede", NotificationManager.IMPORTANCE_MIN))
            g.createNotificationChannel(NotificationChannel("recebidos", "Arquivos recebidos", NotificationManager.IMPORTANCE_DEFAULT))
        }
        val n = construir(this, "arquivos").setContentTitle("Arquivos na rede")
            .setContentText("Este celular aparece para os seus aparelhos")
            .setContentIntent(abrir(this)).setOngoing(true).build()
        try {
            if (Build.VERSION.SDK_INT >= 34) startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE) else startForeground(ID, n)
            if (rede == null) rede = RedeArquivos(this, ::chegou).also { it.iniciar() }
        } catch (e: Exception) {
            Log.e("SimbaArquivos", "não ligou", e)
            rede = null
            stopSelf()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    private fun chegou(de: String, f: File) {
        getSystemService(NotificationManager::class.java).notify(ID + 2, construir(this, "recebidos")
            .setContentTitle("$de enviou para você").setContentText("${f.name} · ${f.parentFile?.name}")
            .setContentIntent(abrir(this)).setAutoCancel(true).build())
    }

    override fun onDestroy() {
        rede?.parar()
        rede = null
        super.onDestroy()
    }

    companion object {
        const val ID = 20

        fun construir(c: Context, canal: String): Notification.Builder =
            (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(c, canal) else @Suppress("DEPRECATION") Notification.Builder(c))
                .setSmallIcon(R.drawable.ic_arquivos)

        private fun abrir(c: Context) = PendingIntent.getActivity(c, 3, Intent(c, MainActivity::class.java)
            .putExtra("aba", "arquivos").addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        fun acertar(c: Context) {
            val i = Intent(c, ServicoArquivos::class.java)
            if (!RedeArquivos.Estado(c).ligado) { c.stopService(i); return }
            try { if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i) else c.startService(i) }
            catch (e: Exception) { Log.w("SimbaArquivos", "serviço: $e") }
        }
    }
}

/** Celular ligou ou o app foi atualizado: volta a aparecer, se estava ligado. */
class AoLigar : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        if (i.action == Intent.ACTION_BOOT_COMPLETED || i.action == Intent.ACTION_MY_PACKAGE_REPLACED) ServicoArquivos.acertar(c)
    }
}

package com.simba.simba_remoto

import android.app.Activity
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.util.Base64
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.ViewOutlineProvider
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** "Fulano quer acessar os arquivos deste celular": aparece mesmo com o app fechado, pela notificação. */
class PedidoArquivos : Activity() {
    class Info(val nome: String, val so: String, val ap: String, val foto: String, val pastas: List<String>)
    class Resposta(val aceito: Boolean, val gravar: Boolean = false, val sempre: Boolean = false, val respondeu: Boolean = true)

    private val minha = trava
    private lateinit var gravar: Switch
    private lateinit var sempre: Switch

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        val info = atual ?: return finish()
        aberta = this
        fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()
        fun fundo(cor: String, raio: Int) = GradientDrawable().apply { setColor(Color.parseColor(cor)); cornerRadius = dp(raio).toFloat() }
        fun texto(t: String, tam: Float, cor: String = "#FFFFFF", forte: Boolean = false) = TextView(this).apply {
            text = t; textSize = tam; setTextColor(Color.parseColor(cor)); if (forte) typeface = Typeface.DEFAULT_BOLD
        }
        val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(20), dp(56), dp(20), dp(32)) }

        val foto = try { Base64.decode(info.foto, Base64.DEFAULT).let { BitmapFactory.decodeByteArray(it, 0, it.size) } } catch (e: Exception) { null }
        val avatar: View = if (foto != null) ImageView(this).apply {
            setImageBitmap(foto); scaleType = ImageView.ScaleType.CENTER_CROP; clipToOutline = true
            outlineProvider = object : ViewOutlineProvider() { override fun getOutline(v: View, o: Outline) = o.setOval(0, 0, v.width, v.height) }
        } else texto(info.nome.take(1).uppercase(), 40f, forte = true).apply { gravity = Gravity.CENTER; background = fundo("#3D7BD9", 60) }
        col.addView(avatar, LinearLayout.LayoutParams(dp(96), dp(96)).apply { gravity = Gravity.CENTER_HORIZONTAL })
        col.addView(texto(info.nome, 22f, forte = true).apply { gravity = Gravity.CENTER; setPadding(0, dp(16), 0, 0) })
        col.addView(texto("quer acessar os arquivos deste celular", 15f, "#A0FFFFFF").apply { gravity = Gravity.CENTER; setPadding(0, dp(4), 0, 0) })
        val so = mapOf("simba" to "Simba OS", "windows" to "Windows", "linux" to "Linux", "android" to "Android")[info.so] ?: "Aparelho"
        col.addView(texto(listOf(so, info.ap).filter { it.isNotEmpty() }.joinToString(" · "), 12.5f, "#CFCFCB").apply {
            background = fundo("#2B2D32", 40); setPadding(dp(12), dp(5), dp(12), dp(5))
        }, LinearLayout.LayoutParams(WRAP_CONTENT, WRAP_CONTENT).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = dp(12); bottomMargin = dp(20) })

        fun opcao(t: String, s: String, ligado: Boolean?): Switch? {
            val l = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL; background = fundo("#222428", 12); setPadding(dp(16), dp(12), dp(12), dp(12)) }
            l.addView(LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                addView(texto(t, 15f)); addView(texto(s, 12.5f, "#80FFFFFF"))
            }, LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f))
            val sw = ligado?.let { v -> Switch(this).apply {
                isChecked = v; contentDescription = t
                val estados = arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf())
                thumbTintList = ColorStateList(estados, intArrayOf(Color.WHITE, Color.parseColor("#B0B0B0")))
                trackTintList = ColorStateList(estados, intArrayOf(Color.parseColor("#2F9E57"), Color.parseColor("#5A5C63")))
            } }
            sw?.let { l.addView(it); l.setOnClickListener { _ -> it.toggle() } }
            col.addView(l, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT).apply { topMargin = dp(8) })
            return sw
        }
        opcao("Ver e copiar arquivos", info.pastas.joinToString(", ").ifEmpty { "Nenhuma pasta escolhida" }, null)
        gravar = opcao("Enviar arquivos para cá", "Desligado: só vê e copia", true)!!
        sempre = opcao("Nunca mais perguntar", "Este aparelho entra direto nas próximas vezes", false)!!
        fun botao(t: String, cor: String, aceito: Boolean) = col.addView(Button(this).apply {
            text = t; textSize = 16f; isAllCaps = false; setTextColor(Color.WHITE); typeface = Typeface.DEFAULT_BOLD
            background = fundo(cor, 12); stateListAnimator = null
            setOnClickListener { responder(Resposta(aceito, gravar.isChecked, aceito && sempre.isChecked)); finish() }
        }, LinearLayout.LayoutParams(MATCH_PARENT, dp(52)).apply { topMargin = dp(if (aceito) 28 else 10) })
        botao("Permitir", "#2F9E57", true)
        botao("Recusar", "#D9443F", false)
        col.addView(texto("Só permita se você conhece este aparelho.", 12.5f, "#80FFFFFF").apply { gravity = Gravity.CENTER; setPadding(0, dp(14), 0, 0) })
        window.statusBarColor = Color.parseColor("#16171A")
        setContentView(ScrollView(this).apply { setBackgroundColor(Color.parseColor("#16171A")); isFillViewport = true; addView(col) })
    }

    override fun onDestroy() {
        if (aberta === this) aberta = null
        if (isFinishing) minha?.countDown()                 // voltar sem escolher = ninguém respondeu
        super.onDestroy()
    }

    companion object {
        private var atual: Info? = null
        private var trava: CountDownLatch? = null
        private var resposta: Resposta? = null
        private var aberta: PedidoArquivos? = null

        private fun responder(r: Resposta) { resposta = r; trava?.countDown() }

        /** Ao voltar para o app com um pedido esperando (o Android pode juntar as notificações e abrir só o app). */
        fun retomar(a: Activity) {
            if (atual != null) a.startActivity(Intent(a, PedidoArquivos::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }

        /** Chamado de um fio do servidor; espera a pessoa por até 60 s. */
        fun perguntar(c: Context, info: Info): Resposta {
            atual = info; resposta = null
            val l = CountDownLatch(1).also { trava = it }
            val g = c.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) g.createNotificationChannel(
                NotificationChannel("pedidos", "Pedidos de acesso aos arquivos", NotificationManager.IMPORTANCE_HIGH))
            val i = Intent(c, PedidoArquivos::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            val b = ServicoArquivos.construir(c, "pedidos").setContentTitle("${info.nome} quer acessar seus arquivos")
                .setContentText("Toque para permitir ou recusar").setAutoCancel(true).setGroup("pedido")
                .setContentIntent(PendingIntent.getActivity(c, 4, i, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            if (Build.VERSION.SDK_INT >= 26) b.setTimeoutAfter(60_000)
            g.notify(ServicoArquivos.ID + 1, b.build())
            // com o app na tela o pedido abre sozinho; em segundo plano o Android só deixa pela notificação
            val p = ActivityManager.RunningAppProcessInfo().also { ActivityManager.getMyMemoryState(it) }
            if (p.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND) c.startActivity(i)
            l.await(60, TimeUnit.SECONDS)
            g.cancel(ServicoArquivos.ID + 1)
            aberta?.let { a -> a.runOnUiThread { a.finish() } }
            atual = null
            return resposta ?: Resposta(false, respondeu = false)
        }
    }
}

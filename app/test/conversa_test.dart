import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/conexao.dart';
import 'package:simba_remoto/conversa.dart';
import 'package:simba_remoto/conversa_tela.dart';

void main() {
  testWidgets('conversa: textos, oferta com Salvar/Recusar, progresso e não lidas', (t) async {
    final c = Conexao('123456789', 'Teste')
      ..fase = Fase.conectado
      ..recursosPc = {'chat'};
    final conv = c.conversa;
    conv.adicionar(Mensagem(id: '1', de: 'outro', tipo: 'texto', texto: 'Oi do PC'));
    conv.adicionar(Mensagem(id: '2', de: 'outro', tipo: 'arquivo', nome: 'relatorio.pdf', tam: 2456000, estado: 'oferta'));
    conv.adicionar(Mensagem(id: '3', de: 'eu', tipo: 'arquivo', nome: 'foto.jpg', tam: 1000000, estado: 'enviando')
      ..feito = 250000);
    expect(conv.naoLidas, 2);
    await t.pumpWidget(MaterialApp(home: ConversaTela(conexao: () => c, nomePc: 'PC da sala')));
    await t.pump();
    expect(conv.naoLidas, 0); // abrir a conversa marca como lidas
    expect(find.text('Oi do PC'), findsOneWidget);
    expect(find.text('relatorio.pdf'), findsOneWidget);
    expect(find.text('Salvar como…'), findsOneWidget);
    expect(find.text('Recusar'), findsOneWidget);
    expect(find.textContaining('Enviando · 244,1 KB de 976,6 KB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    // recusar responde ao PC e muda o estado
    await t.tap(find.text('Recusar'));
    await t.pump();
    expect(conv.porId('2')!.estado, 'recusado');
    expect(find.text('Você recusou'), findsOneWidget);
    // desconectado: sem botões de ação
    c.fase = Fase.encerrado;
    conv.conexaoEncerrada();
    await t.pump(const Duration(seconds: 2));
    expect(find.text('desconectado'), findsOneWidget);
    expect(conv.porId('3')!.estado, 'erro');
    await t.pumpWidget(const SizedBox());
  });
}

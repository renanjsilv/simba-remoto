import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simba_remoto/protocolo/sinal.dart';

// Oferta no formato do libwebrtc (Android): dados + vídeo + áudio só de recebimento
const oferta = 'v=0\r\n'
    'o=- 4611731400430051336 2 IN IP4 127.0.0.1\r\n'
    's=-\r\n'
    't=0 0\r\n'
    'a=group:BUNDLE 0 1 2\r\n'
    'a=extmap-allow-mixed\r\n'
    'a=msid-semantic: WMS\r\n'
    'm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=candidate:1 1 udp 2122260223 192.168.1.50 40001 typ host generation 0 network-id 1\r\n'
    'a=candidate:2 1 tcp 1518280447 192.168.1.50 9 typ host tcptype active generation 0\r\n'
    'a=ice-ufrag:AbCd\r\n'
    'a=ice-pwd:0123456789abcdefghijklmn\r\n'
    'a=ice-options:trickle renomination\r\n'
    'a=fingerprint:sha-256 6B:8B:F0:65:5F:78:E2:51:3B:AC:6F:F3:3F:46:1B:35:DC:B8:5F:64:1A:24:C2:43:F0:A1:58:D0:A1:2C:19:08\r\n'
    'a=setup:actpass\r\n'
    'a=mid:0\r\n'
    'a=sctp-port:5000\r\n'
    'a=max-message-size:262144\r\n'
    'm=video 9 UDP/TLS/RTP/SAVPF 96 97 98\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=rtcp:9 IN IP4 0.0.0.0\r\n'
    'a=candidate:1 1 udp 2122260223 192.168.1.50 40002 typ host generation 0 network-id 1\r\n'
    'a=ice-ufrag:EfGh\r\n'
    'a=ice-pwd:abcdefghijklmn0123456789\r\n'
    'a=ice-options:trickle renomination\r\n'
    'a=fingerprint:sha-256 6B:8B:F0:65:5F:78:E2:51:3B:AC:6F:F3:3F:46:1B:35:DC:B8:5F:64:1A:24:C2:43:F0:A1:58:D0:A1:2C:19:08\r\n'
    'a=setup:actpass\r\n'
    'a=mid:1\r\n'
    'a=extmap:4 urn:ietf:params:rtp-hdrext:sdes:mid\r\n'
    'a=recvonly\r\n'
    'a=rtcp-mux\r\n'
    'a=rtcp-rsize\r\n'
    'a=rtpmap:96 VP8/90000\r\n'
    'a=rtcp-fb:96 nack pli\r\n'
    'a=rtpmap:97 H264/90000\r\n'
    'a=rtcp-fb:97 nack pli\r\n'
    'a=fmtp:97 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f\r\n'
    'a=rtpmap:98 VP9/90000\r\n'
    'm=audio 9 UDP/TLS/RTP/SAVPF 111 63 9 0 8 13 110 126\r\n'
    'c=IN IP4 0.0.0.0\r\n'
    'a=rtcp:9 IN IP4 0.0.0.0\r\n'
    'a=candidate:1 1 udp 2122260223 192.168.1.50 40003 typ host generation 0 network-id 1\r\n'
    'a=candidate:5 1 udp 1686052607 200.1.2.3 40003 typ srflx raddr 192.168.1.50 rport 40003 generation 0\r\n'
    'a=ice-ufrag:IjKl\r\n'
    'a=ice-pwd:mnopqrstuvwxyz0123456789\r\n'
    'a=ice-options:trickle renomination\r\n'
    'a=fingerprint:sha-256 6B:8B:F0:65:5F:78:E2:51:3B:AC:6F:F3:3F:46:1B:35:DC:B8:5F:64:1A:24:C2:43:F0:A1:58:D0:A1:2C:19:08\r\n'
    'a=setup:actpass\r\n'
    'a=mid:2\r\n'
    'a=extmap:1 urn:ietf:params:rtp-hdrext:ssrc-audio-level\r\n'
    'a=extmap:4 urn:ietf:params:rtp-hdrext:sdes:mid\r\n'
    'a=recvonly\r\n'
    'a=rtcp-mux\r\n'
    'a=rtpmap:111 opus/48000/2\r\n'
    'a=rtcp-fb:111 transport-cc\r\n'
    'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
    'a=rtpmap:63 red/48000/2\r\n'
    'a=fmtp:63 111/111\r\n'
    'a=rtpmap:9 G722/8000\r\n'
    'a=rtpmap:0 PCMU/8000\r\n'
    'a=rtpmap:8 PCMA/8000\r\n'
    'a=rtpmap:13 CN/8000\r\n'
    'a=rtpmap:110 telephone-event/48000\r\n'
    'a=rtpmap:126 telephone-event/8000\r\n';

void main() {
  test('áudio enxuto: só Opus, sem candidatos repetidos; vídeo e dados intactos', () {
    final s = enxugarSdp(oferta);
    final audio = s.substring(s.indexOf('m=audio'));
    expect(audio.startsWith('m=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'), isTrue);
    expect(audio.contains('a=candidate'), isFalse);
    expect(audio.contains('a=rtpmap:111 opus/48000/2'), isTrue);
    expect(audio.contains('rtcp-fb'), isFalse);
    expect(audio.contains('G722'), isFalse);
    final video = s.substring(s.indexOf('m=video'), s.indexOf('m=audio'));
    expect(video.contains('a=candidate:1 1 udp'), isTrue);
    expect(video.startsWith('m=video 9 UDP/TLS/RTP/SAVPF 97 96\r\n'), isTrue);
    expect(s.contains(' tcp '), isFalse);
    (File('/tmp/sr-teste/oferta-enxuta.sdp')..createSync(recursive: true)).writeAsStringSync(s);
  });
}

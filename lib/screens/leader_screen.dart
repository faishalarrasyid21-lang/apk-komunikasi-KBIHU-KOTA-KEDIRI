import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../models/app_mode.dart';
import '../models/stage_model.dart';
import '../services/audio_service.dart';
import '../services/online_service.dart';
import '../services/udp_service.dart';

class LeaderScreen extends StatefulWidget {
  final AppMode appMode;
  final String roomId;

  const LeaderScreen({
    super.key,
    this.appMode = AppMode.offline,
    this.roomId = 'KLOTER-01',
  });

  @override
  State<LeaderScreen> createState() => _LeaderScreenState();
}

class _LeaderScreenState extends State<LeaderScreen> {
  final UdpService _udpService = UdpService();
  final OnlineService _onlineService = OnlineService();
  final AudioService _audioService = AudioService();

  HajjStage _currentStage = HajjStage.defaultStages.first;
  bool _isMicOn = false;
  int _connectedCount = 0;
  bool _isOnlineConnected = false;
  double _fontScale = 1.0;
  bool _isHighContrast = false;
  bool _isOtherLeaderSpeaking = false;

  StreamSubscription<int>? _clientCountSub;
  StreamSubscription<bool>? _onlineConnectedSub;
  StreamSubscription<bool>? _otherLeaderSpeakingSub;
  StreamSubscription<int>? _batonClaimedSub;
  StreamSubscription<Uint8List>? _audioSub;
  StreamSubscription<HajjStage>? _stageSub;
  StreamSubscription<bool>? _flushSub;

  bool get _isOnlineMode => widget.appMode == AppMode.online;

  @override
  void initState() {
    super.initState();
    _initServices();
  }

  Future<void> _initServices() async {
    // Selalu init UDP untuk mode offline
    await _udpService.initAsLeader();
    _udpService.sendStage(_currentStage);

    _clientCountSub = _udpService.onClientCountChanged.listen((count) {
      if (mounted) setState(() => _connectedCount = count);
    });

    // Inisialisasi Audio Player & Recorder
    await _audioService.initRecorder();
    await _audioService.initPlayer(); // Pembimbing bisa mendengar rekan saat mic sendiri OFF

    // Dengarkan status jika pembimbing lain sedang memandu doa (Estafet)
    _otherLeaderSpeakingSub = _udpService.onOtherLeaderSpeaking.listen((isSpeaking) {
      if (mounted) setState(() => _isOtherLeaderSpeaking = isSpeaking);
    });

    // Dengarkan jika pembimbing lain mengambil alih estafet
    _batonClaimedSub = _udpService.onBatonClaimed.listen((claimantId) {
      if (_isMicOn && mounted) {
        setState(() => _isMicOn = false);
        _audioService.stopRecording();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                Icon(Icons.swap_calls, color: Colors.white),
                SizedBox(width: 8),
                Expanded(child: Text('⚡ Estafet diambil alih oleh Pembimbing lain.')),
              ],
            ),
            duration: Duration(seconds: 3),
            backgroundColor: Colors.orange,
          ),
        );
      }
    });

    // Terima audio dari pembimbing lain saat mic sendiri sedang OFF
    _audioSub = _udpService.onAudioReceived.listen((chunk) {
      if (!_isMicOn) {
        _audioService.playChunk(chunk);
      }
    });

    // Flush buffer audio saat estafet berganti
    _flushSub = _udpService.onFlushBuffer.listen((_) {
      if (!_isMicOn) {
        _audioService.flushBuffer();
      }
    });

    // Sinkronisasi tahapan jika rekan lain mengubah tahapan doa
    _stageSub = _udpService.onStageReceived.listen((stage) {
      if (mounted && _currentStage.id != stage.id) {
        setState(() => _currentStage = stage);
      }
    });

    // Jika mode online: juga init OnlineService
    if (_isOnlineMode) {
      await _onlineService.connect(
          roomId: widget.roomId, isLeader: true);
      _onlineConnectedSub = _onlineService.onConnected.listen((connected) {
        if (mounted) setState(() => _isOnlineConnected = connected);
      });
    }
  }

  /// Ketuk tombol mic untuk ON / OFF / Ambil Alih Estafet
  void _toggleMic() async {
    if (_isMicOn) {
      // Matikan mic sendiri & serahkan estafet
      setState(() => _isMicOn = false);
      await _audioService.stopRecording();
      _udpService.releaseBaton();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Mic dimatikan. Estafet siap diambil rekan pembimbing.'),
          duration: Duration(seconds: 2),
          backgroundColor: Color(0xFF0D5C3A),
        ),
      );
    } else {
      // Ambil alih estafet & nyalakan mic
      _udpService.claimBaton();
      await _audioService.flushBuffer();
      setState(() {
        _isMicOn = true;
        _isOtherLeaderSpeaking = false;
      });
      await _audioService.startRecording((audioChunk) {
        if (_isMicOn) {
          _udpService.sendAudioChunk(audioChunk);
          if (_isOnlineMode) _onlineService.sendAudioChunk(audioChunk);
        }
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('🎙️ Anda sekarang memegang estafet bimbingan doa.'),
          duration: Duration(seconds: 2),
          backgroundColor: Color(0xFF0D5C3A),
        ),
      );
    }
  }

  void _changeStage(HajjStage stage) {
    setState(() => _currentStage = stage);
    _udpService.sendStage(stage);
    if (_isOnlineMode) _onlineService.sendStage(stage.toJson());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Tahapan disiarkan: ${stage.title}'),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xFF0D5C3A),
      ),
    );
  }

  void _openStageSelector() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        final stages = HajjStage.defaultStages;
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollController) {
            return Column(
              children: [
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    children: [
                      Icon(Icons.format_list_bulleted, color: Color(0xFF0D5C3A)),
                      SizedBox(width: 8),
                      Text(
                        'Pilih Tahapan / Doa untuk Disiarkan',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    itemCount: stages.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = stages[index];
                      final isSelected = item.id == _currentStage.id;
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: isSelected ? const Color(0xFF0D5C3A) : Colors.grey.shade200,
                          foregroundColor: isSelected ? Colors.white : Colors.black87,
                          child: Text('${index + 1}'),
                        ),
                        title: Text(
                          item.title,
                          style: TextStyle(
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                            color: isSelected ? const Color(0xFF0D5C3A) : Colors.black87,
                          ),
                        ),
                        subtitle: Text(
                          item.instruction,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: isSelected
                            ? const Icon(Icons.check_circle, color: Color(0xFF0D5C3A))
                            : null,
                        onTap: () {
                          Navigator.pop(context);
                          _changeStage(item);
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    if (_isMicOn) {
      _audioService.stopRecording();
      _udpService.releaseBaton();
    }
    _clientCountSub?.cancel();
    _onlineConnectedSub?.cancel();
    _otherLeaderSpeakingSub?.cancel();
    _batonClaimedSub?.cancel();
    _audioSub?.cancel();
    _stageSub?.cancel();
    _flushSub?.cancel();
    _audioService.dispose();
    _udpService.close();
    _onlineService.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _isHighContrast ? Colors.white : const Color(0xFFF7F9F8),
      appBar: AppBar(
        title: Text(_isOnlineMode
            ? 'Ketua • Kode: ${widget.roomId}'
            : 'Mode Ketua (Pemancar)'),
        backgroundColor: _isHighContrast ? Colors.black : const Color(0xFF0D5C3A),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: Icon(_isHighContrast ? Icons.wb_sunny : Icons.wb_sunny_outlined),
            tooltip: _isHighContrast ? 'Mode Normal' : 'Mode Anti-Silau (Matahari Terik)',
            onPressed: () {
              setState(() => _isHighContrast = !_isHighContrast);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(_isHighContrast
                      ? '☀️ Mode Anti-Silau Aktif (Kontras Maksimal di Luar Ruangan)'
                      : 'Mode Layar Normal Aktif'),
                  duration: const Duration(seconds: 2),
                  backgroundColor: _isHighContrast ? Colors.black : const Color(0xFF0D5C3A),
                ),
              );
            },
          ),
          if (_isOnlineMode)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(
                _isOnlineConnected ? Icons.cell_tower : Icons.signal_wifi_off,
                color: _isOnlineConnected
                    ? Colors.greenAccent
                    : Colors.orange.shade300,
                size: 20,
              ),
            ),
          IconButton(
            tooltip: 'Kirim Ulang Status',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              _udpService.sendStage(_currentStage);
              if (_isOnlineMode) _onlineService.sendStage(_currentStage.toJson());
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Banner Status Hotspot & Jumlah Jamaah
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: _isHighContrast
                    ? (_connectedCount > 0 ? Colors.white : const Color(0xFFFFF9C4))
                    : (_connectedCount > 0 ? const Color(0xFFE8F5E9) : const Color(0xFFFFF3E0)),
                border: _isHighContrast
                    ? const Border(bottom: BorderSide(color: Colors.black, width: 2.0))
                    : null,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.wifi_tethering,
                    color: _isHighContrast
                        ? Colors.black
                        : (_connectedCount > 0 ? const Color(0xFF2E7D32) : Colors.orange.shade800),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _connectedCount > 0
                          ? '$_connectedCount Jamaah Terhubung • Siaran Audio Aktif'
                          : 'Hotspot Aktif: Menunggu HP Jamaah tersambung...',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _isHighContrast
                            ? Colors.black
                            : (_connectedCount > 0 ? const Color(0xFF1B5E20) : Colors.orange.shade900),
                      ),
                    ),
                  ),
                  if (_connectedCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: _isHighContrast ? Colors.black : const Color(0xFF0D5C3A),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '$_connectedCount HP',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Toolbar Pengatur Ukuran Font Doa
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _isHighContrast ? Colors.black : Colors.grey.shade300,
                          width: _isHighContrast ? 2.0 : 1.0,
                        ),
                        boxShadow: _isHighContrast
                            ? []
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.03),
                                  blurRadius: 6,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.format_size,
                            size: 20,
                            color: _isHighContrast ? Colors.black : const Color(0xFF0D5C3A),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Ukuran Teks Doa',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _isHighContrast ? Colors.black : Colors.black87,
                              ),
                            ),
                          ),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: _fontScale > 0.85
                                  ? () => setState(() => _fontScale = (_fontScale - 0.15).clamp(0.85, 1.75))
                                  : null,
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _isHighContrast
                                      ? (_fontScale <= 0.85 ? Colors.grey.shade200 : Colors.black)
                                      : (_fontScale <= 0.85 ? Colors.grey.shade100 : const Color(0xFFE8F5E9)),
                                  borderRadius: BorderRadius.circular(8),
                                  border: _isHighContrast ? Border.all(color: Colors.black) : null,
                                ),
                                child: Text(
                                  'A -',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: _isHighContrast
                                        ? (_fontScale <= 0.85 ? Colors.grey : Colors.white)
                                        : (_fontScale <= 0.85 ? Colors.grey : const Color(0xFF0D5C3A)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: 'Ketuk untuk kembali ke 100%',
                            child: InkWell(
                              onTap: () => setState(() => _fontScale = 1.0),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _isHighContrast ? Colors.white : Colors.grey.shade100,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: _isHighContrast ? Colors.black : Colors.grey.shade300,
                                  ),
                                ),
                                child: Text(
                                  '${(_fontScale * 100).round()}%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _isHighContrast ? Colors.black : Colors.black87,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: _fontScale < 1.75
                                  ? () => setState(() => _fontScale = (_fontScale + 0.15).clamp(0.85, 1.75))
                                  : null,
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: _isHighContrast
                                      ? (_fontScale >= 1.75 ? Colors.grey.shade200 : Colors.black)
                                      : (_fontScale >= 1.75 ? Colors.grey.shade100 : const Color(0xFF0D5C3A)),
                                  borderRadius: BorderRadius.circular(8),
                                  border: _isHighContrast ? Border.all(color: Colors.black) : null,
                                ),
                                child: Text(
                                  'A +',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: _isHighContrast
                                        ? (_fontScale >= 1.75 ? Colors.grey : Colors.white)
                                        : (_fontScale >= 1.75 ? Colors.grey : Colors.white),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Kartu Tahapan Saat Ini
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _isHighContrast
                              ? Colors.black
                              : const Color(0xFF0D5C3A).withValues(alpha: 0.3),
                          width: _isHighContrast ? 2.5 : 1.0,
                        ),
                        boxShadow: _isHighContrast
                            ? []
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.04),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: _isHighContrast
                                      ? Colors.black
                                      : const Color(0xFF0D5C3A).withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  _currentStage.category.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _isHighContrast ? Colors.white : const Color(0xFF0D5C3A),
                                  ),
                                ),
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _isHighContrast ? Colors.black : const Color(0xFF0D5C3A),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: _openStageSelector,
                                icon: const Icon(Icons.swap_horiz, size: 16),
                                label: const Text('Ubah Tahapan', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _currentStage.title,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: _isHighContrast ? Colors.black : Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _currentStage.instruction,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: _isHighContrast ? FontWeight.bold : FontWeight.normal,
                              color: _isHighContrast ? Colors.black87 : Colors.black54,
                            ),
                          ),
                          if (_currentStage.arabicText != null) ...[
                            const SizedBox(height: 14),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: _isHighContrast ? Colors.white : const Color(0xFFF9FBF9),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: _isHighContrast ? Colors.black : Colors.grey.shade200,
                                  width: _isHighContrast ? 1.5 : 1.0,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    _currentStage.arabicText!,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontSize: 22 * _fontScale,
                                      fontWeight: _isHighContrast ? FontWeight.w900 : FontWeight.bold,
                                      color: _isHighContrast ? Colors.black : const Color(0xFF0D5C3A),
                                      height: 1.6,
                                    ),
                                  ),
                                  if (_currentStage.latinText != null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      _currentStage.latinText!,
                                      textAlign: TextAlign.left,
                                      style: TextStyle(
                                        fontSize: 12 * _fontScale,
                                        fontStyle: FontStyle.italic,
                                        fontWeight: _isHighContrast ? FontWeight.bold : FontWeight.normal,
                                        color: _isHighContrast ? Colors.black : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 30),

                    // Section Tombol Mic & Status Estafet
                    // 1. Kartu Status Estafet
                    Container(
                      margin: const EdgeInsets.only(bottom: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: _isMicOn
                            ? (_isHighContrast ? Colors.white : Colors.red.shade50)
                            : (_isOtherLeaderSpeaking
                                ? (_isHighContrast ? Colors.white : Colors.orange.shade50)
                                : (_isHighContrast ? Colors.white : const Color(0xFFE8F5E9))),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _isHighContrast
                              ? Colors.black
                              : (_isMicOn
                                  ? Colors.red.shade400
                                  : (_isOtherLeaderSpeaking
                                      ? Colors.orange.shade400
                                      : const Color(0xFF0D5C3A).withValues(alpha: 0.3))),
                          width: _isHighContrast ? 2.0 : 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _isMicOn
                                ? Icons.record_voice_over
                                : (_isOtherLeaderSpeaking ? Icons.headphones_rounded : Icons.swap_calls_rounded),
                            color: _isHighContrast
                                ? Colors.black
                                : (_isMicOn
                                    ? Colors.red.shade700
                                    : (_isOtherLeaderSpeaking ? Colors.orange.shade900 : const Color(0xFF0D5C3A))),
                            size: 24,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _isMicOn
                                      ? 'ANDA SEDANG MEMEGANG ESTAFET'
                                      : (_isOtherLeaderSpeaking
                                          ? 'REKAN PEMBIMBING SEDANG MEMANDU'
                                          : 'ESTAFET BEBAS: SIAP MEMANDU'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: _isHighContrast
                                        ? Colors.black
                                        : (_isMicOn
                                            ? Colors.red.shade900
                                            : (_isOtherLeaderSpeaking ? Colors.orange.shade900 : const Color(0xFF1B5E20))),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _isMicOn
                                      ? 'Suara Anda disiarkan langsung ke seluruh jamaah.'
                                      : (_isOtherLeaderSpeaking
                                          ? 'Suara rekan terdengar di earphone. Ketuk tombol untuk ambil alih.'
                                          : 'Ketuk tombol mic di bawah untuk mulai memandu doa.'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: _isHighContrast ? Colors.black87 : Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    Center(
                      child: Column(
                        children: [
                          GestureDetector(
                            onTap: _toggleMic,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              width: 125,
                              height: 125,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _isMicOn
                                    ? Colors.red.shade600
                                    : (_isOtherLeaderSpeaking
                                        ? Colors.orange.shade800
                                        : (_isHighContrast ? Colors.black : const Color(0xFF0D5C3A))),
                                border: _isHighContrast ? Border.all(color: Colors.black, width: 3) : null,
                                boxShadow: [
                                  BoxShadow(
                                    color: (_isMicOn
                                            ? Colors.red
                                            : (_isOtherLeaderSpeaking ? Colors.orange : const Color(0xFF0D5C3A)))
                                        .withValues(alpha: 0.35),
                                    blurRadius: _isMicOn ? 22 : 12,
                                    spreadRadius: _isMicOn ? 6 : 2,
                                    offset: const Offset(0, 5),
                                  ),
                                ],
                              ),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    _isMicOn
                                        ? Icons.mic_rounded
                                        : (_isOtherLeaderSpeaking ? Icons.swap_calls_rounded : Icons.mic_none_rounded),
                                    color: Colors.white,
                                    size: 42,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _isMicOn
                                        ? 'MIC AKTIF'
                                        : (_isOtherLeaderSpeaking ? 'AMBIL ALIH' : 'SIAP BICARA'),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                  if (_isOtherLeaderSpeaking && !_isMicOn)
                                    const Text(
                                      'ESTAFET',
                                      style: TextStyle(color: Colors.white70, fontSize: 9, fontWeight: FontWeight.bold),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _isMicOn
                                ? '🔴 Sedang menyiarkan suara ke jamaah\n(Ketuk untuk mematikan / serahkan estafet)'
                                : (_isOtherLeaderSpeaking
                                    ? '⚡ Rekan sedang memandu doa\n(Ketuk untuk ambil alih estafet kapan saja)'
                                    : 'Ketuk tombol untuk mulai memandu doa'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: (_isMicOn || _isOtherLeaderSpeaking) ? FontWeight.bold : FontWeight.normal,
                              color: _isMicOn
                                  ? Colors.red.shade700
                                  : (_isOtherLeaderSpeaking ? Colors.orange.shade900 : Colors.black54),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 30),

                    // Tombol Cepat Darurat
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red.shade700,
                        side: BorderSide(color: Colors.red.shade300),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: () {
                        final alertStage = HajjStage.defaultStages.firstWhere((s) => s.id == 'kumpul_darurat');
                        _changeStage(alertStage);
                      },
                      icon: const Icon(Icons.warning_amber_rounded),
                      label: const Text(
                        'Siarkan Pengumuman: Kumpul di Titik Temu',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

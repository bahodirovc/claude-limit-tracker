import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../services/approval_service.dart';
import '../services/notification_service.dart';
import '../widgets/claude_ring.dart';

class ApprovalsTab extends StatefulWidget {
  final ValueChanged<int>? onPendingCountChanged;

  const ApprovalsTab({super.key, this.onPendingCountChanged});

  @override
  State<ApprovalsTab> createState() => _ApprovalsTabState();
}

class _ApprovalsTabState extends State<ApprovalsTab> {
  final _service = ApprovalService();
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();

  String _savedUrl = '';
  String _savedToken = '';
  bool _connected = false;
  String? _hostName;
  String? _error;
  bool _showConfig = false;
  bool _saving = false;
  final Set<String> _busyIds = {};
  final Set<String> _notifiedIds = {};

  List<ApprovalRequest> _pending = [];
  List<ApprovalHistoryItem> _history = [];
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _loadAndStartPolling();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAndStartPolling() async {
    final cfg = await _service.loadConfig();
    if (!mounted) return;
    setState(() {
      _savedUrl = cfg.url;
      _savedToken = cfg.token;
      _urlCtrl.text = cfg.url;
      _tokenCtrl.text = cfg.token;
      _showConfig = cfg.url.isEmpty || cfg.token.isEmpty;
    });

    if (cfg.url.isNotEmpty && cfg.token.isNotEmpty) {
      await _pollOnce();
    }

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      if (_savedUrl.isNotEmpty && _savedToken.isNotEmpty) {
        _pollOnce();
      }
    });
  }

  Future<void> _pollOnce() async {
    if (_savedUrl.isEmpty || _savedToken.isEmpty) return;
    try {
      final result = await _service.fetchPending(
        url: _savedUrl,
        token: _savedToken,
      );
      for (final req in result.pending) {
        if (_notifiedIds.add(req.id)) {
          NotificationService.showApprovalAlert(
            id: req.id,
            toolName: req.toolName,
            summary: req.summary,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _pending = result.pending;
        _history = result.history;
        _connected = true;
        _error = null;
      });
      widget.onPendingCountChanged?.call(result.pending.length);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _connected = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _saveAndConnect() async {
    final url = _urlCtrl.text.trim();
    final token = _tokenCtrl.text.trim();
    if (url.isEmpty || token.isEmpty) {
      setState(() => _error = 'URL va Auth Token ni kiriting');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final host = await _service.testConnection(url: url, token: token);
      await _service.saveConfig(url: url, token: token);
      if (!mounted) return;
      setState(() {
        _savedUrl = url;
        _savedToken = token;
        _hostName = host;
        _connected = true;
        _showConfig = false;
        _saving = false;
      });
      await _pollOnce();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kompyuterga ulandi: $host')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _connected = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _decide(ApprovalRequest req, String decision) async {
    setState(() => _busyIds.add(req.id));
    try {
      await _service.sendDecision(
        url: _savedUrl,
        token: _savedToken,
        id: req.id,
        decision: decision,
      );
      await _pollOnce();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            decision == 'allow'
                ? 'Ruxsat berildi: ${req.toolName}'
                : 'Rad etildi: ${req.toolName}',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Xatolik: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyIds.remove(req.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
      children: [
        // Connection header card
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.cardSurface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.cardBorder.withValues(alpha: 0.7)),
          ),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _connected
                      ? const Color(0xFF30A46C)
                      : AppColors.coral,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _connected
                          ? 'PC Bridge Connected${_hostName != null ? ' ($_hostName)' : ''}'
                          : 'PC Bridge Disconnected',
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (_error != null)
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.coral,
                          fontSize: 11.5,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      )
                    else
                      Text(
                        _connected
                            ? 'Listening for Claude Code permissions'
                            : 'Run start_bridge.ps1 on your PC to connect',
                        style: const TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 11.5,
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _showConfig = !_showConfig),
                icon: Icon(
                  _showConfig ? Icons.expand_less : Icons.tune_rounded,
                  color: AppColors.creamPill,
                ),
              ),
            ],
          ),
        ),

        if (_showConfig) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.cardSurface.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'PC Bridge Settings',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _urlCtrl,
                  style: const TextStyle(color: AppColors.textPrimary, fontSize: 13.5),
                  decoration: InputDecoration(
                    labelText: 'Bridge URL (Wi-Fi / Tailscale)',
                    hintText: 'http://100.x.y.z:8765',
                    labelStyle: const TextStyle(color: AppColors.textMuted),
                    hintStyle: TextStyle(color: AppColors.textMuted.withValues(alpha: 0.5)),
                    filled: true,
                    fillColor: AppColors.bgDark,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.cardBorder),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tokenCtrl,
                  style: const TextStyle(color: AppColors.textPrimary, fontSize: 13.5),
                  decoration: InputDecoration(
                    labelText: 'Auth Token',
                    hintText: 'Token shown in start_bridge.ps1',
                    labelStyle: const TextStyle(color: AppColors.textMuted),
                    hintStyle: TextStyle(color: AppColors.textMuted.withValues(alpha: 0.5)),
                    filled: true,
                    fillColor: AppColors.bgDark,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: AppColors.cardBorder),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.coral,
                    foregroundColor: AppColors.bgDark,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _saving ? null : _saveAndConnect,
                  child: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.bgDark,
                          ),
                        )
                      : const Text(
                          'Save & Connect',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Pending Approvals (${_pending.length})',
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_savedUrl.isNotEmpty)
              GestureDetector(
                onTap: _pollOnce,
                child: const Icon(
                  Icons.refresh_rounded,
                  color: AppColors.textMuted,
                  size: 20,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),

        if (_pending.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            decoration: BoxDecoration(
              color: AppColors.cardSurface.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppColors.cardBorder.withValues(alpha: 0.5),
              ),
            ),
            child: const Column(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  color: AppColors.textMuted,
                  size: 36,
                ),
                SizedBox(height: 10),
                Text(
                  'Kutilayotgan ruxsatlar yo\'q',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Kompyuteringizda Claude Code ruxsat so\'raganda Allow / Deny tugmalari shu yerda chiqadi.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          )
        else
          ..._pending.map(_buildPendingCard),

        if (_history.isNotEmpty) ...[
          const SizedBox(height: 22),
          const Text(
            'Recent Decisions',
            style: TextStyle(
              color: AppColors.textMuted,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          ..._history.take(8).map(_buildHistoryRow),
        ],
      ],
    );
  }

  Widget _buildPendingCard(ApprovalRequest req) {
    final busy = _busyIds.contains(req.id);
    final timeStr = DateFormat('HH:mm:ss').format(req.createdAt);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.coral.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.coral.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  req.toolName,
                  style: const TextStyle(
                    color: AppColors.coral,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              Text(
                timeStr,
                style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5),
              ),
            ],
          ),
          if (req.cwd.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              req.cwd,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0A1020),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cardBorder),
            ),
            child: Text(
              req.summary,
              style: const TextStyle(
                color: AppColors.creamPill,
                fontSize: 13,
                fontFamily: 'monospace',
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFF6B6B),
                    side: const BorderSide(color: Color(0xFF5A2A35)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: busy ? null : () => _decide(req, 'deny'),
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: const Text(
                    'Deny',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.coral,
                    foregroundColor: AppColors.bgDark,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: busy ? null : () => _decide(req, 'allow'),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text(
                    'Allow',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryRow(ApprovalHistoryItem item) {
    final allowed = item.decision == 'allow';
    final timeStr = DateFormat('HH:mm').format(item.decidedAt);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.cardSurface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.cardBorder.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(
            allowed ? Icons.check_circle_rounded : Icons.cancel_rounded,
            color: allowed ? const Color(0xFF30A46C) : const Color(0xFFFF6B6B),
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.toolName,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  item.summary,
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11.5,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            timeStr,
            style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

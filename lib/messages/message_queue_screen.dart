import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../common/anr_theme.dart';
import '../common/server.dart';
import '../reports/report_charts.dart';
import '../staff/staff_access.dart';
import 'message_widgets.dart';
import 'sms_message.dart';

HttpsCallable _fn(String name) =>
    serverAction(name, timeout: const Duration(seconds: 130));

/// "Simulated: nothing is sent" etc.
String smsModeLabel(Object? mode) => switch (mode) {
      'simulated' => 'Simulated: nothing is sent to passengers',
      'test' => 'Test: Notify.lk, approved test numbers only',
      'production' => 'Live: Notify.lk to passengers, with a daily limit',
      _ => 'Invalid settings: nothing is sent',
    };

String _shortModeTitle(Object? mode) => switch (mode) {
      'simulated' => 'Simulated',
      'test' => 'Test mode',
      'production' => 'Live · Notify.lk',
      _ => 'Invalid setup',
    };

int _asInt(Object? v) => v is num ? v.toInt() : 0;

/// Owner Corbel Ocean Blue view of every text message, gateway health, and
/// queue tools.
class MessageQueueScreen extends StatefulWidget {
  /// [initialFilter]: a status to show first (e.g. "unknown" from Home).
  const MessageQueueScreen({super.key, this.initialFilter});
  final String? initialFilter;

  @override
  State<MessageQueueScreen> createState() => _MessageQueueScreenState();
}

class _MessageQueueScreenState extends State<MessageQueueScreen> {
  static const pageSize = 25;
  late String? filter = widget.initialFilter;
  final docs = <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  final searchController = TextEditingController();
  String quickQuery = '';
  bool loading = false;
  bool more = false;
  bool busy = false;
  String? busyAction;
  String? error;
  Map<String, dynamic>? settings;
  String? settingsError;
  String? notice;
  bool noticeIsError = false;
  Map<String, dynamic>? accountCheck;

  @override
  void initState() {
    super.initState();
    loadSettings();
    load(reset: true);
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> loadSettings() async {
    try {
      final r = await _fn('smsSettingsStatus').call();
      if (mounted) {
        setState(() {
          settings = Map<String, dynamic>.from(r.data as Map);
          settingsError = null;
        });
      }
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => settingsError = e.message ?? e.code);
    } catch (_) {
      if (mounted) setState(() => settingsError = 'Could not load settings.');
    }
  }

  Future<void> load({required bool reset}) async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
      if (reset) docs.clear();
    });
    try {
      Query<Map<String, dynamic>> q =
          FirebaseFirestore.instance.collection('message_outbox');
      if (filter != null) q = q.where('status', isEqualTo: filter);
      q = q.orderBy('createdAt', descending: true).limit(pageSize);
      if (docs.isNotEmpty) q = q.startAfterDocument(docs.last);
      final snap = await q.get(const GetOptions(source: Source.server));
      if (!mounted) return;
      setState(() {
        docs.addAll(snap.docs);
        more = snap.docs.length == pageSize;
      });
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not load messages. Check the '
            'connection (and, on a real project, that indexes are deployed).');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> processNow() async {
    setState(() {
      busy = true;
      busyAction = 'process';
      notice = null;
      noticeIsError = false;
    });
    try {
      final r = Map<String, dynamic>.from(
          (await _fn('processMessageQueue').call()).data as Map);
      notice = 'Checked ${r['tried']} due message(s); '
          '${r['interrupted']} interrupted attempt(s) marked "outcome '
          'unknown".';
    } on FirebaseFunctionsException catch (e) {
      notice = 'Not done: ${e.message ?? e.code}';
      noticeIsError = true;
    } catch (_) {
      notice = 'Result unknown. Refresh the list.';
      noticeIsError = true;
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      busyAction = null;
    });
    await loadSettings();
    await load(reset: true);
  }

  Future<void> checkAccount() async {
    setState(() {
      busy = true;
      busyAction = 'account';
      notice = null;
      noticeIsError = false;
    });
    try {
      final r = Map<String, dynamic>.from(
          (await _fn('checkSmsAccount').call()).data as Map);
      accountCheck = r;
      if (r['ok'] == true) {
        notice = 'Notify.lk account ${r['active'] == true ? 'active' : 'NOT active'}'
            '${r['balance'] == null ? '' : ', balance ${r['balance']}'}. '
            'No message was sent.';
        noticeIsError = r['active'] != true;
      } else {
        notice = '${r['problem']}';
        noticeIsError = true;
      }
    } on FirebaseFunctionsException catch (e) {
      notice = 'Not checked: ${e.message ?? e.code}';
      noticeIsError = true;
    } catch (_) {
      notice = 'Could not check the account.';
      noticeIsError = true;
    }
    if (mounted) {
      setState(() {
        busy = false;
        busyAction = null;
      });
    }
  }

  List<SmsMessage> get _messages =>
      [for (final d in docs) SmsMessage(d.id, d.data())];

  List<SmsMessage> _filteredMessages(List<SmsMessage> all) {
    final q = quickQuery.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all.where((m) {
      return m.shortRef.toLowerCase().contains(q) ||
          m.recipient.toLowerCase().contains(q) ||
          m.kindLabel.toLowerCase().contains(q) ||
          m.statusLabel.toLowerCase().contains(q) ||
          m.explanation.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    if (!access.isOwner) {
      return CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Text messages'),
          ),
          body: const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CorbelGlassPane(
                child: Text(
                  'Only the owner can see the text message queue.',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final s = settings;
    final allMessages = _messages;
    final visibleMessages = _filteredMessages(allMessages);
    final wideHeader = MediaQuery.sizeOf(context).width >= 680;

    return CorbelBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          title: const BarTitle('Text messages'),
          actions: [
            if (wideHeader && s != null)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Center(
                  child: _ModeHeaderPill(mode: s['mode']),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton(
                style: IconButton.styleFrom(
                  backgroundColor: AnrColors.glassStrong,
                  side: const BorderSide(color: AnrColors.glassRim),
                ),
                onPressed: loading
                    ? null
                    : () {
                        loadSettings();
                        load(reset: true);
                      },
                icon: const Icon(Icons.refresh_rounded),
                tooltip: 'Refresh',
              ),
            ),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1400),
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 1020;
                final pad = wide ? 24.0 : 14.0;
                return RefreshIndicator(
                  onRefresh: () async {
                    await Future.wait([loadSettings(), load(reset: true)]);
                  },
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(pad, 6, pad, 28),
                    children: [
                      if (settingsError != null && s == null) ...[
                        CorbelGlassPane(
                          color: AnrColors.downSoft,
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline,
                                  color: AnrColors.down),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  settingsError!,
                                  style: const TextStyle(
                                    color: AnrColors.down,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      if (wide) ...[
                        _kpiStrip(s, box.maxWidth),
                        const SizedBox(height: 18),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 4,
                              child: _sidebarColumn(s, allMessages),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              flex: 8,
                              child: _queuePane(allMessages, visibleMessages),
                            ),
                          ],
                        ),
                      ] else ...[
                        // Mobile: one compact Royal Blue Gateway Control card
                        // with status, quota, balance, and 1-tap actions,
                        // followed immediately by the Outbox messages list.
                        _mobileGatewayBanner(s, allMessages),
                        const SizedBox(height: 14),
                        _queuePane(allMessages, visibleMessages),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Compact mobile Royal Blue gateway control card: puts gateway mode,
  /// balance, daily quota, monthly usage, TinyURL status, and 1-tap actions
  /// into ONE crisp panel so Outbox messages start immediately below.
  Widget _mobileGatewayBanner(
    Map<String, dynamic>? s,
    List<SmsMessage> loaded,
  ) {
    final isProd = s?['mode'] == 'production';
    final sentToday =
        _asInt(isProd ? (s?['sentToday']) : (s?['testSentToday']));
    final dailyLimit = _asInt(s?['dailyLimit']);
    final ratio = dailyLimit > 0 ? (sentToday / dailyLimit).clamp(0.0, 1.0) : 0.0;
    final monthMsgs = _asInt(s?['monthMessages']);
    final monthParts = _asInt(s?['monthParts']);
    final failedCount = loaded.where((m) => m.status == 'failed').length;
    final unknownCount = loaded.where((m) => m.status == 'unknown').length;
    final tinyOn = s?['shortLinks'] == 'tinyurl' && s?['tinyUrlTokenSet'] == true;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          colors: [AnrColors.navy, AnrColors.ocean, Color(0xFF1A5CB8)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: const Color(0x4438BDF8)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x2E0A2240),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s == null ? 'SMS GATEWAY' : _shortModeTitle(s['mode']),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      s == null
                          ? 'Loading gateway settings…'
                          : 'Sender: ${s['senderId']} · TinyURL ${tinyOn ? 'ON' : 'Off'}',
                      style: const TextStyle(
                        color: AnrColors.tileSky,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (accountCheck?['balance'] != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0x2838BDF8),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0x667DD3FC)),
                  ),
                  child: Text(
                    'Bal: ${accountCheck!['balance']}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0x1CFFFFFF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x2EFFFFFF)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        s == null
                            ? 'Today: —'
                            : 'Today: $sentToday / $dailyLimit',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      'Month: $monthMsgs msgs · $monthParts parts',
                      style: const TextStyle(
                        color: Color(0xD8E2F1FF),
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 6,
                    backgroundColor: const Color(0x2EFFFFFF),
                    color: ratio >= 1.0
                        ? const Color(0xFFFCA5A5)
                        : const Color(0xFF38BDF8),
                  ),
                ),
              ],
            ),
          ),
          if (failedCount > 0 || unknownCount > 0) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (failedCount > 0)
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      setState(() => filter = 'failed');
                      load(reset: true);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0x38EF4444),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x88FCA5A5)),
                      ),
                      child: Text(
                        '$failedCount failed · Tap to view',
                        style: const TextStyle(
                          color: Color(0xFFFEE2E2),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                if (unknownCount > 0)
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      setState(() => filter = 'unknown');
                      load(reset: true);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0x38F59E0B),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x88FCD34D)),
                      ),
                      child: Text(
                        '$unknownCount to check',
                        style: const TextStyle(
                          color: Color(0xFFFEF3C7),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: busy ? null : processNow,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFBAE6FD),
                    foregroundColor: AnrColors.navy,
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: busyAction == 'process'
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AnrColors.navy,
                          ),
                        )
                      : const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Process due'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: busy ? null : checkAccount,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0x1EFFFFFF),
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0x557DD3FC)),
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  icon: busyAction == 'account'
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.account_balance_outlined, size: 16),
                  label: const Text('Check balance'),
                ),
              ),
            ],
          ),
          if (notice != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: noticeIsError
                    ? const Color(0x38EF4444)
                    : const Color(0x2E10B981),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: noticeIsError
                      ? const Color(0x77FCA5A5)
                      : const Color(0x776EE7B7),
                ),
              ),
              child: Text(
                notice!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _kpiStrip(Map<String, dynamic>? s, double width) {
    final cols = width >= 960 ? 4 : (width >= 520 ? 2 : 1);
    final isProd = s?['mode'] == 'production';
    final sentToday =
        _asInt(isProd ? (s?['sentToday']) : (s?['testSentToday']));
    final dailyLimit = _asInt(s?['dailyLimit']);
    final remaining = (dailyLimit - sentToday).clamp(0, dailyLimit);
    final ratio = dailyLimit > 0 ? (sentToday / dailyLimit).clamp(0.0, 1.0) : 0.0;

    final monthMsgs = _asInt(s?['monthMessages']);
    final monthParts = _asInt(s?['monthParts']);
    final avgParts = monthMsgs > 0 ? (monthParts / monthMsgs) : 0.0;
    final testRecipients = (s?['testRecipients'] as List?) ?? const [];

    final shortLinksLabel = switch (s?['shortLinks']) {
      'tinyurl' => 'TinyURL',
      'simulated' => 'Simulated',
      'none' => 'Off',
      null => 'Loading…',
      _ => 'Invalid (off)',
    };
    final addrLabel = switch (s?['customerLinkAddress']) {
      'public' => 'Public HTTPS',
      'local' => 'Local only',
      null => '—',
      _ => 'Not configured',
    };

    final tiles = [
      // 1. Gateway & Sender
      CorbelTile(
        color: AnrColors.tileSky,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _TileEyebrow(
              icon: Icons.cell_tower_rounded,
              label: 'SMS GATEWAY',
            ),
            const SizedBox(height: 10),
            Text(
              s == null ? 'Loading…' : _shortModeTitle(s['mode']),
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: AnrColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s == null
                  ? 'Reading server settings'
                  : 'Sender: ${s['senderId']}'
                      '${s['senderIdValid'] == true ? '' : ' (invalid)'}',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xCC14202A),
              ),
            ),
            const SizedBox(height: 12),
            _TileFooterPill(
              good: s?['credentialsSet'] == true,
              text: s == null
                  ? 'Checking credentials…'
                  : s['credentialsSet'] == true
                      ? 'Notify.lk credentials set'
                      : 'Notify.lk credentials not set',
            ),
          ],
        ),
      ),

      // 2. Daily Quota
      CorbelTile(
        color: AnrColors.tileMint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TileEyebrow(
              icon: Icons.speed_rounded,
              label: isProd ? 'CUSTOMER SENDS TODAY' : 'TEST SENDS TODAY',
            ),
            const SizedBox(height: 10),
            Text(
              s == null ? '—' : '$sentToday of $dailyLimit',
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: AnrColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s == null
                  ? 'Daily safety cap'
                  : remaining > 0
                      ? '$remaining remaining before daily cap'
                      : 'Daily limit reached for today',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: (s != null && remaining == 0)
                    ? AnrColors.down
                    : const Color(0xCC14202A),
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 7,
                backgroundColor: const Color(0x2814202A),
                color: remaining == 0 && dailyLimit > 0
                    ? AnrColors.down
                    : AnrColors.ocean,
              ),
            ),
          ],
        ),
      ),

      // 3. Monthly Usage / Approved Test Numbers
      CorbelTile(
        color: AnrColors.tileMist,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TileEyebrow(
              icon: isProd
                  ? Icons.calendar_month_rounded
                  : Icons.verified_user_outlined,
              label: isProd ? 'THIS MONTH USAGE' : 'APPROVED TEST NUMBERS',
            ),
            const SizedBox(height: 10),
            Text(
              s == null
                  ? '—'
                  : isProd
                      ? '$monthMsgs messages'
                      : '${testRecipients.length} number${testRecipients.length == 1 ? '' : 's'}',
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: AnrColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s == null
                  ? 'Monthly SMS part estimate'
                  : isProd
                      ? '$monthParts SMS parts (Notify.lk charges per part)'
                      : testRecipients.isEmpty
                          ? 'No test numbers configured'
                          : testRecipients.join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xCC14202A),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              isProd && monthMsgs > 0
                  ? 'Avg ${avgParts.toStringAsFixed(1)} parts per message'
                  : 'Server-enforced protection',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AnrColors.muted,
              ),
            ),
          ],
        ),
      ),

      // 4. Short Links & Ticket Address
      CorbelTile(
        color: AnrColors.tileIce,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _TileEyebrow(
              icon: Icons.link_rounded,
              label: 'TICKET SHORT LINKS',
            ),
            const SizedBox(height: 10),
            Text(
              shortLinksLabel,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
                color: AnrColors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s == null
                  ? 'Checking shortener status'
                  : 'Customer links: $addrLabel',
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: Color(0xCC14202A),
              ),
            ),
            const SizedBox(height: 12),
            _TileFooterPill(
              good: s?['tinyUrlTokenSet'] == true,
              neutral: s?['shortLinks'] != 'tinyurl',
              text: s == null
                  ? 'Checking token…'
                  : 'TinyURL token: ${s['tinyUrlTokenSet'] == true ? 'set' : 'not set'}',
            ),
          ],
        ),
      ),
    ];

    if (cols == 4) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < tiles.length; i++) ...[
              Expanded(child: tiles[i]),
              if (i < tiles.length - 1) const SizedBox(width: 14),
            ],
          ],
        ),
      );
    }
    if (cols == 2) {
      return Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: tiles[0]),
                const SizedBox(width: 12),
                Expanded(child: tiles[1]),
              ],
            ),
          ),
          const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: tiles[2]),
                const SizedBox(width: 12),
                Expanded(child: tiles[3]),
              ],
            ),
          ),
        ],
      );
    }
    final cardW = (width * 0.78).clamp(220.0, 285.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 8, left: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Gateway status',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AnrColors.navy,
                  ),
                ),
              ),
              Text(
                'Swipe (4) →',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AnrColors.faint,
                ),
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < tiles.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                SizedBox(
                  width: cardW,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 152),
                    child: tiles[i],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _sidebarColumn(Map<String, dynamic>? s, List<SmsMessage> loaded) {
    final isProd = s?['mode'] == 'production';
    final sentToday =
        _asInt(isProd ? (s?['sentToday']) : (s?['testSentToday']));
    final dailyLimit = _asInt(s?['dailyLimit']);
    final quotaRatio =
        dailyLimit > 0 ? (sentToday / dailyLimit).clamp(0.0, 1.0) : 0.0;
    final canCheckProvider =
        s?['mode'] == 'test' || s?['mode'] == 'production';
    final hasLowCredit =
        loaded.any((m) => m.reason == 'insufficient_credit');
    final missingTinyToken =
        s?['shortLinks'] == 'tinyurl' && s?['tinyUrlTokenSet'] != true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Deep Ocean Hero Gateway Card
        CorbelTile(
          color: AnrColors.ocean,
          dark: true,
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'GATEWAY CONTROL',
                          style: TextStyle(
                            color: AnrColors.tileSky,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                          ),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Daily Send Quota',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (accountCheck?['ok'] == true &&
                      accountCheck?['balance'] != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x269FDCE0),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x559FDCE0)),
                      ),
                      child: Text(
                        'Bal: ${accountCheck!['balance']}',
                        style: const TextStyle(
                          color: AnrColors.tileMint,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              CorbelArcGauge(
                ratio: quotaRatio,
                valueText: s == null ? '—' : '${(quotaRatio * 100).round()}%',
                subtitle: s == null
                    ? 'Loading daily quota…'
                    : '$sentToday of $dailyLimit sends used today',
                dark: true,
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0x18FFFFFF),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0x22FFFFFF)),
                ),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    s == null
                        ? (settingsError ?? 'Loading server SMS configuration…')
                        : 'Mode: ${smsModeLabel(s['mode'])}',
                    style: const TextStyle(
                      color: Color(0xEBFFFFFF),
                      fontSize: 12.5,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AnrColors.tileSky,
                  foregroundColor: AnrColors.ink,
                  disabledBackgroundColor: const Color(0x449FCBEF),
                  disabledForegroundColor: const Color(0x99FFFFFF),
                  minimumSize: const Size.fromHeight(46),
                ),
                onPressed: busy ? null : processNow,
                icon: busyAction == 'process'
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AnrColors.ink,
                        ),
                      )
                    : const Icon(Icons.play_arrow_rounded),
                label: const Text('Process due messages now'),
              ),
              if (canCheckProvider) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0x16FFFFFF),
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0x44FFFFFF)),
                    minimumSize: const Size.fromHeight(44),
                  ),
                  onPressed: busy ? null : checkAccount,
                  icon: busyAction == 'account'
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.account_balance_outlined, size: 18),
                  label: const Text('Check Notify.lk account'),
                ),
              ],
              if (notice != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: noticeIsError
                        ? const Color(0x38FF8A75)
                        : const Color(0x289FDCE0),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: noticeIsError
                          ? const Color(0x88FF9E8A)
                          : const Color(0x669FDCE0),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        noticeIsError
                            ? Icons.warning_amber_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 18,
                        color: noticeIsError
                            ? const Color(0xFFFFC1B4)
                            : AnrColors.tileMint,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            notice!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              height: 1.38,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Contextual alert when Notify.lk credit is low
        if (hasLowCredit) ...[
          CorbelGlassPane(
            color: const Color(0xE8FBE8E3),
            padding: const EdgeInsets.all(16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0x22B1412A),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.account_balance_wallet_outlined,
                    color: AnrColors.down,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Notify.lk SMS credit needed',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AnrColors.down,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Recent messages reached Notify.lk but failed due to '
                        'insufficient credit. Top up your Notify.lk account, '
                        'then tap any failed message to resend.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.38,
                          color: AnrColors.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Loaded Queue Breakdown & Operational Transparency Card
        CorbelGlassPane(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Loaded queue breakdown',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.ink,
                      ),
                    ),
                  ),
                  Text(
                    '${loaded.length} msg${loaded.length == 1 ? '' : 's'}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AnrColors.muted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _QueueBreakdownBar(messages: loaded),
              if (missingTinyToken) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: AnrColors.warnSoft,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline_rounded,
                          size: 16, color: AnrColors.warn),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'TinyURL token is not set on the server yet, so full '
                          'ticket links are sent until TINYURL_API_TOKEN is '
                          'added to Cloudflare Secrets.',
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.35,
                            color: AnrColors.ink,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const Divider(height: 24),
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.shield_outlined, size: 16, color: AnrColors.blue),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Notify.lk does not report delivery, so "Accepted by '
                      'provider" is the last status it gives. Settings are '
                      'changed on the server only.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AnrColors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _queuePane(
      List<SmsMessage> allMessages, List<SmsMessage> visibleMessages) {
    return CorbelGlassPane(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header + Quick Search
          LayoutBuilder(
            builder: (context, box) {
              final stack = box.maxWidth < 560;
              final titleBlock = Wrap(
                spacing: 10,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Outbox activity',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: AnrColors.ink,
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                    decoration: BoxDecoration(
                      color: AnrColors.tileIce,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      quickQuery.trim().isEmpty
                          ? '${allMessages.length}${more ? '+' : ''} loaded'
                          : '${visibleMessages.length} of ${allMessages.length}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AnrColors.ocean,
                      ),
                    ),
                  ),
                ],
              );

              final searchField = SizedBox(
                width: stack ? double.infinity : 270,
                height: 40,
                child: TextField(
                  controller: searchController,
                  onChanged: (v) => setState(() => quickQuery = v),
                  style: const TextStyle(fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'Filter ref, phone, or type…',
                    hintStyle:
                        const TextStyle(fontSize: 13, color: AnrColors.faint),
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: quickQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              searchController.clear();
                              setState(() => quickQuery = '');
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 0,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: const BorderSide(color: AnrColors.line),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: const BorderSide(color: AnrColors.line),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide:
                          const BorderSide(color: AnrColors.blue, width: 1.4),
                    ),
                  ),
                ),
              );

              if (stack) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    titleBlock,
                    const SizedBox(height: 12),
                    searchField,
                  ],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [titleBlock, searchField],
              );
            },
          ),
          const SizedBox(height: 14),

          // Single-row horizontal scrollable Status Filter Chips (fast thumb access)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                for (var i = 0; i < messageStatusFilters.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  ChoiceChip(
                    label: Text(messageStatusFilters[i].label),
                    selected: filter == messageStatusFilters[i].value,
                    onSelected: loading
                        ? null
                        : (_) {
                            setState(
                                () => filter = messageStatusFilters[i].value);
                            load(reset: true);
                          },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (loading)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: const LinearProgressIndicator(minHeight: 4),
              ),
            ),

          if (error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AnrColors.downSoft,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: AnrColors.down),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      error!,
                      style: const TextStyle(
                        color: AnrColors.down,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          if (!loading && visibleMessages.isEmpty && error == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 42),
              child: Column(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      color: AnrColors.tileIce,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.sms_outlined,
                      size: 26,
                      color: AnrColors.ocean,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    quickQuery.trim().isNotEmpty
                        ? 'No loaded messages match "$quickQuery".'
                        : 'No messages.',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AnrColors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    quickQuery.trim().isNotEmpty
                        ? 'Clear the filter or load more messages below.'
                        : 'Messages queued for bookings, payments, and updates '
                            'will appear here.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AnrColors.muted,
                    ),
                  ),
                ],
              ),
            ),

          for (final m in visibleMessages)
            MessageTile(
              message: m,
              showBooking: true,
              onChanged: () => load(reset: true),
            ),

          if (more && !loading)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: () => load(reset: false),
                  icon: const Icon(Icons.expand_more_rounded),
                  label: const Text('Load more messages'),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ModeHeaderPill extends StatelessWidget {
  const _ModeHeaderPill({required this.mode});
  final Object? mode;

  @override
  Widget build(BuildContext context) {
    final (dot, bg, fg) = switch (mode) {
      'production' => (AnrColors.up, AnrColors.upSoft, AnrColors.up),
      'test' => (AnrColors.warn, AnrColors.warnSoft, AnrColors.warn),
      'simulated' => (AnrColors.blue, AnrColors.tileIce, AnrColors.ocean),
      _ => (AnrColors.down, AnrColors.downSoft, AnrColors.down),
    };
    return CorbelStatusDot(
      label: _shortModeTitle(mode),
      dotColor: dot,
      backgroundColor: bg,
      textColor: fg,
    );
  }
}

class _TileEyebrow extends StatelessWidget {
  const _TileEyebrow({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(icon, size: 15, color: const Color(0xB814202A)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.7,
                color: Color(0xB814202A),
              ),
            ),
          ),
        ],
      );
}

class _TileFooterPill extends StatelessWidget {
  const _TileFooterPill({
    required this.good,
    required this.text,
    this.neutral = false,
  });

  final bool good;
  final bool neutral;
  final String text;

  @override
  Widget build(BuildContext context) {
    final dot = good
        ? AnrColors.up
        : (neutral ? AnrColors.muted : AnrColors.warn);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0x88FFFFFF),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AnrColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueBreakdownBar extends StatelessWidget {
  const _QueueBreakdownBar({required this.messages});
  final List<SmsMessage> messages;

  @override
  Widget build(BuildContext context) {
    var accepted = 0;
    var queued = 0;
    var failed = 0;
    var unknown = 0;
    var skipped = 0;
    for (final m in messages) {
      switch (m.status) {
        case 'accepted' || 'delivered':
          accepted++;
        case 'queued' || 'processing':
          queued++;
        case 'failed':
          failed++;
        case 'unknown':
          unknown++;
        default:
          skipped++;
      }
    }
    final items = [
      (label: 'Accepted', count: accepted, color: AnrColors.up),
      (label: 'Queued', count: queued, color: AnrColors.blue),
      (label: 'Failed', count: failed, color: AnrColors.down),
      (label: 'Unknown', count: unknown, color: AnrColors.warn),
      (label: 'Not sent', count: skipped, color: AnrColors.faint),
    ];
    final total = messages.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: Container(
            height: 10,
            color: AnrColors.well,
            child: total == 0
                ? null
                : Row(
                    children: [
                      for (final it in items)
                        if (it.count > 0)
                          Expanded(
                            flex: it.count,
                            child: Container(color: it.color),
                          ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            for (final it in items)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: it.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${it.label}: ${it.count}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AnrColors.muted,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

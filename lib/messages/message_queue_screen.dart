import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import '../staff/staff_access.dart';
import 'message_widgets.dart';
import 'sms_message.dart';
import '../common/server.dart';

HttpsCallable _fn(String name) =>
    serverAction(name, timeout: const Duration(seconds: 130));

/// "Simulated: nothing is sent" etc.
String smsModeLabel(Object? mode) => switch (mode) {
      'simulated' => 'Simulated: nothing is sent to passengers',
      'test' => 'Test: Notify.lk, approved test numbers only',
      'production' => 'Live: Notify.lk to passengers, with a daily limit',
      _ => 'Invalid settings: nothing is sent',
    };

/// Owner view of every text message, the masked settings, and queue tools.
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
  bool loading = false;
  bool more = false;
  bool busy = false;
  String? error;
  Map<String, dynamic>? settings;
  String? settingsError;
  String? notice;

  @override
  void initState() {
    super.initState();
    loadSettings();
    load(reset: true);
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
    setState(() { busy = true; notice = null; });
    try {
      final r = Map<String, dynamic>.from(
          (await _fn('processMessageQueue').call()).data as Map);
      notice = 'Checked ${r['tried']} due message(s); '
          '${r['interrupted']} interrupted attempt(s) marked "outcome '
          'unknown".';
    } on FirebaseFunctionsException catch (e) {
      notice = 'Not done: ${e.message ?? e.code}';
    } catch (_) {
      notice = 'Result unknown. Refresh the list.';
    }
    if (!mounted) return;
    setState(() => busy = false);
    await loadSettings();
    await load(reset: true);
  }

  Future<void> checkAccount() async {
    setState(() { busy = true; notice = null; });
    try {
      final r = Map<String, dynamic>.from(
          (await _fn('checkSmsAccount').call()).data as Map);
      notice = r['ok'] == true
          ? 'Notify.lk account ${r['active'] == true ? 'active' : 'NOT active'}'
              '${r['balance'] == null ? '' : ', balance ${r['balance']}'}. '
              'No message was sent.'
          : '${r['problem']}';
    } on FirebaseFunctionsException catch (e) {
      notice = 'Not checked: ${e.message ?? e.code}';
    } catch (_) {
      notice = 'Could not check the account.';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final access = StaffAccess.of(context);
    final theme = Theme.of(context);
    if (!access.isOwner) {
      return Scaffold(appBar: AppBar(title: const Text('Text messages')),
          body: const Center(child: Text('Only the owner can see the text '
              'message queue.')));
    }
    final s = settings;
    return Scaffold(
      appBar: AppBar(title: const Text('Text messages'), actions: [
        IconButton(onPressed: loading ? null : () {
          loadSettings();
          load(reset: true);
        }, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
      ]),
      body: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: s == null
                  ? Text(settingsError ?? 'Loading settings…')
                  : Column(crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                      Semantics(liveRegion: true, child: Text(
                          'Mode: ${smsModeLabel(s['mode'])}',
                          style: const TextStyle(fontWeight: FontWeight.w700))),
                      Text('Sender name: ${s['senderId']}'
                          '${s['senderIdValid'] == true ? '' : ' (invalid)'}'
                          ' · Notify.lk account details on the server: '
                          '${s['credentialsSet'] == true ? 'set' : 'not set'}'),
                      if (s['mode'] == 'production')
                        Text('Customer messages today: ${s['sentToday']} of '
                            '${s['dailyLimit']} · This month: '
                            '${s['monthMessages']} messages, '
                            '${s['monthParts']} SMS parts (Notify.lk '
                            'charges per part)')
                      else
                        Text('Approved test numbers: '
                            '${(s['testRecipients'] as List?)?.isEmpty ?? true
                                ? 'none' : (s['testRecipients'] as List)
                                    .join(', ')}'
                            ' · Test sends today: ${s['testSentToday']} of '
                            '${s['dailyLimit']}'),
                      Text('Short links: ${switch (s['shortLinks']) {
                        'tinyurl' => 'TinyURL',
                        'simulated' => 'simulated',
                        'none' => 'off',
                        _ => 'invalid setting (off)',
                      }} · TinyURL token on the server: '
                          '${s['tinyUrlTokenSet'] == true ? 'set' : 'not set'}'
                          ' · Customer link address: '
                          '${switch (s['customerLinkAddress']) {
                            'public' => 'public HTTPS',
                            'local' => 'local only (not shortened)',
                            _ => 'not configured',
                          }}'),
                      const Text('Notify.lk does not report delivery, so '
                          '"Accepted by provider" is the last status it '
                          'gives. Settings are changed on the server only.'),
                    ]),
            ),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: busy ? null : processNow,
              icon: const Icon(Icons.play_arrow_outlined),
              label: const Text('Process due messages now'),
            ),
            if (s?['mode'] == 'test' || s?['mode'] == 'production')
              OutlinedButton.icon(
                onPressed: busy ? null : checkAccount,
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Check Notify.lk account'),
              ),
          ]),
          if (notice != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(liveRegion: true, child: Text(notice!)),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final f in messageStatusFilters)
              ChoiceChip(
                label: Text(f.label),
                selected: filter == f.value,
                onSelected: loading ? null : (_) {
                  setState(() => filter = f.value);
                  load(reset: true);
                },
              ),
          ]),
          const SizedBox(height: 8),
          if (error != null)
            Text(error!, style: TextStyle(color: theme.colorScheme.error)),
          if (!loading && docs.isEmpty && error == null)
            const Text('No messages.'),
          for (final d in docs)
            MessageTile(message: SmsMessage(d.id, d.data()), showBooking: true,
                onChanged: () => load(reset: true)),
          if (loading) const LinearProgressIndicator(),
          if (more && !loading)
            TextButton(onPressed: () => load(reset: false),
                child: const Text('Load more')),
        ]),
      )),
    );
  }
}

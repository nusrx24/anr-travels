import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'common/anr_theme.dart';

/// 2026 Corbel Royal Blue Luxury Coach Seat Layout Studio.
class SeatLayoutScreen extends StatefulWidget {
  const SeatLayoutScreen({
    super.key,
    required this.busName,
    required this.registration,
    required this.currentSeatCount,
  });

  final String busName;
  final String registration;
  final int currentSeatCount;

  @override
  State<SeatLayoutScreen> createState() => _SeatLayoutScreenState();
}

class _SeatLayoutScreenState extends State<SeatLayoutScreen> {
  List<int> cells = [];

  int revision = 0;
  int requiredSeats = 0;

  bool loading = true;
  bool saving = false;
  bool dirty = false;
  bool leaving = false;

  String? loadError;

  String get busId => widget.registration
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9]'), '');

  DocumentReference<Map<String, dynamic>> get draftRef =>
      FirebaseFirestore.instance.collection('bus_layout_drafts').doc(busId);

  DocumentReference<Map<String, dynamic>> get busRef =>
      FirebaseFirestore.instance.collection('buses').doc(busId);

  int get actualSeats => cells.where((number) => number > 0).length;

  List<int> referenceTemplate() {
    // Six columns: two seats, aisle, three seats.
    // Zero represents an empty position.
    return [
      for (int row = 0; row < 9; row++) ...[
        row * 5 + 1,
        row * 5 + 2,
        0,
        row * 5 + 3,
        row * 5 + 4,
        row * 5 + 5,
      ],
      0, 0, 0, 46, 47, 48,
      49, 50, 51, 52, 53, 54,
    ];
  }

  @override
  void initState() {
    super.initState();
    requiredSeats = widget.currentSeatCount;
    loadDraft();
  }

  void showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<bool> confirmDiscard() async {
    if (!dirty) return true;

    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Discard unsaved changes?'),
            content: const Text(
              'Changes since the last save will be lost.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Keep editing'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Discard'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> leaveScreen() async {
    if (saving || leaving) return;
    leaving = true;

    final discard = await confirmDiscard();
    if (!mounted) return;

    if (!discard) {
      leaving = false;
      return;
    }

    setState(() => dirty = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> reloadDraft() async {
    if (loading || saving) return;
    final discard = await confirmDiscard();
    if (!mounted || !discard) return;
    await loadDraft();
  }

  Future<void> loadDraft() async {
    setState(() {
      loading = true;
      loadError = null;
    });

    try {
      final busSnapshot =
          await busRef.get(const GetOptions(source: Source.server));
      final draftSnapshot =
          await draftRef.get(const GetOptions(source: Source.server));

      final bus = busSnapshot.data();
      if (bus == null) {
        throw StateError('Bus profile was not found.');
      }

      final count = bus['seatCount'];
      if (count is! int || count < 1 || count > 100) {
        throw StateError('The bus profile has an invalid seat count.');
      }

      List<int> loadedCells = referenceTemplate();
      int loadedRevision = 0;

      if (draftSnapshot.exists) {
        final draft = draftSnapshot.data()!;
        final rawCells = draft['cells'];
        final savedRevision = draft['revision'];

        if (draft['status'] != 'draft' ||
            draft['columns'] != 6 ||
            rawCells is! List ||
            rawCells.isEmpty ||
            rawCells.length > 180 ||
            rawCells.length % 6 != 0 ||
            savedRevision is! int ||
            savedRevision < 1) {
          throw StateError('The saved draft has an invalid format.');
        }

        loadedCells = rawCells.map<int>((value) {
          if (value is! int || value < 0 || value > 999) {
            throw StateError(
              'The saved draft contains an invalid seat number.',
            );
          }
          return value;
        }).toList();

        loadedRevision = savedRevision;
      }

      if (!mounted) return;
      setState(() {
        cells = loadedCells;
        requiredSeats = count;
        revision = loadedRevision;
        dirty = false;
      });
    } on FirebaseException catch (error) {
      if (!mounted) return;
      setState(() {
        loadError = 'Could not load the layout (${error.code}). '
            'Check your connection and the layout-draft Firestore rules.';
      });
    } on StateError catch (error) {
      if (!mounted) return;
      setState(() => loadError = error.message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        loadError = 'Could not read the saved layout. Please try again.';
      });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> editCell(int index) async {
    if (saving || loading) return;

    final usedNumbers = <int>{
      for (int i = 0; i < cells.length; i++)
        if (i != index && cells[i] > 0) cells[i],
    };

    final result = await showDialog<int>(
      context: context,
      builder: (_) => _SeatEditDialog(
        currentNumber: cells[index],
        usedNumbers: usedNumbers,
      ),
    );

    if (!mounted || result == null || result == cells[index]) return;

    setState(() {
      cells[index] = result;
      dirty = true;
    });
  }

  Future<void> saveDraft() async {
    if (saving || loading || loadError != null) return;

    final numbers = cells.where((number) => number > 0).toList();
    if (numbers.length != numbers.toSet().length) {
      showMessage('Correct duplicate seat numbers before saving.');
      return;
    }

    if (numbers.length != requiredSeats) {
      showMessage(
        'The layout has ${numbers.length} seats, '
        'but this bus profile requires $requiredSeats.',
      );
      return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      showMessage('Please sign in again.');
      return;
    }

    final savedCells = List<int>.from(cells);
    final expectedRevision = revision;

    setState(() => saving = true);

    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final busSnapshot = await transaction.get(busRef);
        final existingDraft = await transaction.get(draftRef);

        final currentBus = busSnapshot.data();
        if (currentBus == null ||
            currentBus['seatCount'] != numbers.length) {
          throw StateError(
            'The bus seat count changed. Reload before saving.',
          );
        }

        final currentRevision =
            existingDraft.exists ? existingDraft.data()!['revision'] : 0;

        if (currentRevision != expectedRevision) {
          throw StateError(
            'This draft changed on another device. '
            'Reload and review it before saving.',
          );
        }

        transaction.set(draftRef, {
          'status': 'draft',
          'columns': 6,
          'cells': savedCells,
          'seatCount': numbers.length,
          'revision': expectedRevision + 1,
          'updatedBy': user.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });

      if (!mounted) return;
      setState(() {
        revision = expectedRevision + 1;
        dirty = false;
      });

      showMessage(
        'Layout draft saved. Verification is still required '
        'before using it for bookings.',
      );
    } on StateError catch (error) {
      showMessage(error.message);
    } on FirebaseException catch (error) {
      showMessage(
        'Save could not be confirmed (${error.code}). '
        'Reload before trying again.',
      );
    } catch (_) {
      showMessage(
        'Save could not be confirmed. Reload before trying again.',
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void addEmptyRow() {
    if (saving || cells.length >= 180) return;
    setState(() {
      cells.addAll(List<int>.filled(6, 0));
      dirty = true;
    });
  }

  bool get canRemoveLastRow =>
      cells.length > 6 &&
      cells.sublist(cells.length - 6).every((number) => number == 0);

  void removeEmptyLastRow() {
    if (saving || !canRemoveLastRow) return;
    setState(() {
      cells.removeRange(cells.length - 6, cells.length);
      dirty = true;
    });
  }

  Widget _buildCoachCell(int index, {bool compact = false}) {
    final number = cells[index];
    final empty = number == 0;

    return Padding(
      padding: EdgeInsets.all(compact ? 2.0 : 3.5),
      child: Semantics(
        button: true,
        label: empty
            ? 'Empty position. Tap to add a seat.'
            : 'Seat $number. Tap to edit.',
        child: Material(
          color: empty ? const Color(0x55FFFFFF) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(compact ? 10 : 13),
            side: BorderSide(
              color: empty
                  ? const Color(0x451565C0)
                  : const Color(0x881565C0),
              width: empty ? 1 : 1.3,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: saving ? null : () => editCell(index),
            child: SizedBox(
              height: compact ? 54 : 60,
              child: empty
                  ? const Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_rounded,
                                size: 15, color: AnrColors.faint),
                            Text(
                              'Gap',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: AnrColors.faint,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : Column(
                      children: [
                        // Subtle luxury headrest cap
                        Container(
                          height: compact ? 6 : 8,
                          margin: EdgeInsets.fromLTRB(
                            compact ? 5 : 8,
                            4,
                            compact ? 5 : 8,
                            0,
                          ),
                          decoration: BoxDecoration(
                            color: AnrColors.tileSky,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  number.toString().padLeft(2, '0'),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: AnrColors.navy,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _coachChassis({bool compact = false}) {
    final rowCount = cells.length ~/ 6;
    return CorbelGlassPane(
      padding: EdgeInsets.all(compact ? 10 : 18),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            padding: EdgeInsets.fromLTRB(
              compact ? 8 : 14,
              14,
              compact ? 8 : 14,
              18,
            ),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F8FF),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: const Color(0x441565C0), width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x140A2240),
                  blurRadius: 24,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              children: [
                // Windshield Canopy
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AnrColors.navy, AnrColors.ocean],
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.arrow_upward_rounded,
                          size: 14, color: AnrColors.tileSky),
                      SizedBox(width: 6),
                      Text(
                        'FRONT · WINDSHIELD',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // Door & Driver Cockpit Strip
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AnrColors.tileSky,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.sensor_door_outlined,
                              size: 14, color: AnrColors.navy),
                          SizedBox(width: 4),
                          Text(
                            'DOOR',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.navy,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x381565C0)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.album_outlined,
                              size: 14, color: AnrColors.ocean),
                          SizedBox(width: 4),
                          Text(
                            'DRIVER (VERIFY)',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: AnrColors.ocean,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (int row = 0; row < rowCount; row++)
                  Row(
                    children: [
                      for (int col = 0; col < 6; col++) ...[
                        if (col == 2) SizedBox(width: compact ? 5 : 8),
                        Expanded(
                          child: _buildCoachCell(
                            row * 6 + col,
                            compact: compact,
                          ),
                        ),
                      ],
                    ],
                  ),
                const SizedBox(height: 12),
                const Text(
                  'BACK OF COACH',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: AnrColors.faint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _controlPanel({required bool showSaveInline}) {
    final matches = actualSeats == requiredSeats;
    final saveStatus = dirty
        ? 'Unsaved changes'
        : revision == 0
            ? 'Template not saved yet'
            : 'Saved draft · revision $revision';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Royal Blue Coach Header Card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              colors: [AnrColors.navy, AnrColors.ocean, Color(0xFF1A5CB8)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: const Color(0x5538BDF8), width: 1.2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x2838BDF8),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x5538BDF8)),
                ),
                child: const Text(
                  'DRAFT STUDIO · AWAITING VERIFICATION',
                  style: TextStyle(
                    color: AnrColors.tileSky,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                widget.busName,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${widget.registration} · $saveStatus',
                style: const TextStyle(
                  color: Color(0xCCFFFFFF),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0x1EFFFFFF),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0x337DD3FC)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Placed vs. required seats',
                          style: TextStyle(
                            color: Color(0xCCFFFFFF),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: matches
                                ? const Color(0x339FDCE0)
                                : const Color(0x44F87171),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '$actualSeats / $requiredSeats',
                            style: TextStyle(
                              color: matches
                                  ? const Color(0xFFBAE6FD)
                                  : const Color(0xFFFECACA),
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!matches) ...[
                      const SizedBox(height: 6),
                      Text(
                        actualSeats > requiredSeats
                            ? 'Remove ${actualSeats - requiredSeats} seat(s) to match this coach profile.'
                            : 'Tap ${requiredSeats - actualSeats} Gap slot(s) to place missing seat(s).',
                        style: const TextStyle(
                          color: Color(0xFFFEE2E2),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (showSaveInline) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFBAE6FD),
                    foregroundColor: AnrColors.navy,
                    disabledBackgroundColor: const Color(0x38FFFFFF),
                    disabledForegroundColor: const Color(0x99FFFFFF),
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed:
                      saving || (!dirty && revision > 0) ? null : saveDraft,
                  icon: saving
                      ? const SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AnrColors.navy,
                          ),
                        )
                      : const Icon(Icons.save_rounded),
                  label: Text(saving ? 'Saving…' : 'Save layout draft'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Row & Editing Controls Card
        CorbelGlassPane(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Chassis rows & editing',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AnrColors.navy,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                '• Tap a seat to change its number or clear it.\n'
                '• Tap a Gap tile to place a seat.\n'
                '• To move a seat, clear the old slot and place it in the new position.\n'
                '• Left and right are from a passenger facing forward.',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.48,
                  color: AnrColors.muted,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: saving || cells.length >= 180 ? null : addEmptyRow,
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add empty row at back'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed:
                    saving || !canRemoveLastRow ? null : removeEmptyLastRow,
                icon: const Icon(Icons.remove_rounded),
                label: const Text('Remove empty last row'),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AnrColors.tileIce,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text(
                  'Saving a draft never modifies already-opened trips. Each '
                  'trip takes a clean snapshot of the coach layout.',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: AnrColors.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 960;

    return PopScope(
      canPop: !dirty && !saving,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !saving) leaveScreen();
      },
      child: CorbelBackdrop(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Seat Layout Studio'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 14),
                child: IconButton(
                  style: IconButton.styleFrom(
                    backgroundColor: AnrColors.glassStrong,
                    side: const BorderSide(color: AnrColors.glassRim),
                  ),
                  onPressed: loading || saving ? null : reloadDraft,
                  tooltip: 'Reload saved draft',
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ),
            ],
          ),
          body: loading
              ? const Center(
                  child: CircularProgressIndicator(color: AnrColors.blue),
                )
              : loadError != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: CorbelGlassPane(
                            color: AnrColors.downSoft,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  loadError!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: AnrColors.down,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: loadDraft,
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1320),
                        child: ListView(
                          padding: EdgeInsets.fromLTRB(
                            wide ? 24 : 14,
                            6,
                            wide ? 24 : 14,
                            wide ? 28 : 20,
                          ),
                          children: [
                            if (wide)
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 7, child: _coachChassis()),
                                  const SizedBox(width: 20),
                                  Expanded(
                                    flex: 5,
                                    child: _controlPanel(showSaveInline: true),
                                  ),
                                ],
                              )
                            else ...[
                              _controlPanel(showSaveInline: false),
                              const SizedBox(height: 16),
                              _coachChassis(compact: true),
                            ],
                          ],
                        ),
                      ),
                    ),
          bottomNavigationBar: wide || loading || loadError != null
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AnrColors.blue,
                        foregroundColor: Colors.white,
                        minimumSize: const Size.fromHeight(50),
                      ),
                      onPressed:
                          saving || (!dirty && revision > 0) ? null : saveDraft,
                      icon: saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.save_rounded),
                      label: Text(saving ? 'Saving…' : 'Save layout draft'),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _SeatEditDialog extends StatefulWidget {
  const _SeatEditDialog({
    required this.currentNumber,
    required this.usedNumbers,
  });

  final int currentNumber;
  final Set<int> usedNumbers;

  @override
  State<_SeatEditDialog> createState() => _SeatEditDialogState();
}

class _SeatEditDialogState extends State<_SeatEditDialog> {
  final formKey = GlobalKey<FormState>();
  late final TextEditingController controller;

  @override
  void initState() {
    super.initState();
    controller = TextEditingController(
      text:
          widget.currentNumber == 0 ? '' : widget.currentNumber.toString(),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void apply() {
    if (!formKey.currentState!.validate()) return;
    Navigator.of(context).pop(int.parse(controller.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.currentNumber == 0 ? 'Add a seat here' : 'Edit seat',
      ),
      content: Form(
        key: formKey,
        child: TextFormField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => apply(),
          decoration: const InputDecoration(
            labelText: 'Seat number',
            helperText: 'Unique number from 1 to 999',
          ),
          validator: (value) {
            final number = int.tryParse((value ?? '').trim());
            if (number == null || number < 1 || number > 999) {
              return 'Enter a number from 1 to 999';
            }
            if (widget.usedNumbers.contains(number)) {
              return 'This seat number is already used';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (widget.currentNumber != 0)
          TextButton(
            onPressed: () => Navigator.of(context).pop(0),
            style: TextButton.styleFrom(foregroundColor: AnrColors.down),
            child: const Text('Remove seat'),
          ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AnrColors.blue,
            foregroundColor: Colors.white,
          ),
          onPressed: apply,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

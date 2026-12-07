import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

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
      FirebaseFirestore.instance
          .collection('bus_layout_drafts')
          .doc(busId);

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
                onPressed: () {
                  Navigator.of(dialogContext).pop(false);
                },
                child: const Text('Keep editing'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(dialogContext).pop(true);
                },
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
      if (mounted) {
        Navigator.of(context).pop();
      }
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
      final busSnapshot = await busRef.get(
        const GetOptions(source: Source.server),
      );

      final draftSnapshot = await draftRef.get(
        const GetOptions(source: Source.server),
      );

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
      if (mounted) {
        setState(() => loading = false);
      }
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

        final currentRevision = existingDraft.exists
            ? existingDraft.data()!['revision']
            : 0;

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
      if (mounted) {
        setState(() => saving = false);
      }
    }
  }

  void addEmptyRow() {
    if (saving || cells.length >= 180) return;

    setState(() {
      cells.addAll(List<int>.filled(6, 0));
      dirty = true;
    });
  }

  bool get canRemoveLastRow {
    return cells.length > 6 &&
        cells.sublist(cells.length - 6).every((number) => number == 0);
  }

  void removeEmptyLastRow() {
    if (saving || !canRemoveLastRow) return;

    setState(() {
      cells.removeRange(cells.length - 6, cells.length);
      dirty = true;
    });
  }

  Widget buildCell(int index) {
    final number = cells[index];
    final empty = number == 0;
    final colors = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(3),
      child: Semantics(
        button: true,
        label: empty
            ? 'Empty position. Tap to add a seat.'
            : 'Seat $number. Tap to edit.',
        child: Material(
          color: empty ? colors.surfaceContainerLow : colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(
              color: empty ? colors.outlineVariant : colors.primary,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: saving ? null : () => editCell(index),
            child: SizedBox(
              height: 64,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    empty ? Icons.add : Icons.event_seat_outlined,
                    size: 20,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    empty ? 'Gap' : number.toString().padLeft(2, '0'),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildEditor() {
    final colors = Theme.of(context).colorScheme;

    final saveStatus = dirty
        ? 'Unsaved changes'
        : revision == 0
            ? 'Template not saved'
            : 'Saved draft · revision $revision';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              widget.busName,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 4),
            Text(widget.registration),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Text(
                'DRAFT — awaiting verification.\n\n'
                'Tap a seat to renumber or remove it. '
                'Tap a gap to add a seat. Keep aisle and door spaces clear.\n\n'
                'This is a layout editor, not a booking screen.',
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Seats: $actualSeats / $requiredSeats',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: actualSeats == requiredSeats
                    ? colors.onSurface
                    : colors.error,
              ),
            ),
            const SizedBox(height: 4),
            Text(saveStatus),
            if (actualSeats != requiredSeats) ...[
              const SizedBox(height: 8),
              const Text(
                'Add or remove seats to match the saved bus seat count '
                'before saving this draft.',
              ),
            ],
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                border: Border.all(color: colors.outlineVariant),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  const Text(
                    'FRONT OF BUS ↑',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Left and right are from a passenger facing forward.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12),
                  ),
                  const Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: EdgeInsets.all(12),
                      child: Column(
                        children: [
                          Icon(Icons.drive_eta_outlined),
                          Text(
                            'Driver: verify',
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (int row = 0; row < cells.length ~/ 6; row++)
                    Row(
                      children: [
                        for (int column = 0; column < 6; column++)
                          Expanded(
                            child: buildCell(row * 6 + column),
                          ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  const Text('BACK OF BUS'),
                  const SizedBox(height: 8),
                ],
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: saving || cells.length >= 180
                  ? null
                  : addEmptyRow,
              icon: const Icon(Icons.add),
              label: const Text('Add empty row at back'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: saving || !canRemoveLastRow
                  ? null
                  : removeEmptyLastRow,
              child: const Text('Remove empty last row'),
            ),
            const SizedBox(height: 16),
            const Text(
              'To move a seat: remove it from its old position, then add '
              'the same number in the new position.\n\n'
              'Saving a draft does not change the bus profile’s seat count '
              'or change a layout already copied into an opened trip.',
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !dirty && !saving,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !saving) {
          leaveScreen();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Edit seat layout'),
          actions: [
            IconButton(
              onPressed: loading || saving ? null : reloadDraft,
              tooltip: 'Reload saved draft',
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: loading
            ? const Center(
                child: CircularProgressIndicator(),
              )
            : loadError != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            loadError!,
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: loadDraft,
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  )
                : buildEditor(),
        bottomNavigationBar: loading || loadError != null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: FilledButton.icon(
                    onPressed:
                        saving || (!dirty && revision > 0) ? null : saveDraft,
                    icon: saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        saving ? 'Saving…' : 'Save layout draft',
                      ),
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
      text: widget.currentNumber == 0
          ? ''
          : widget.currentNumber.toString(),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void apply() {
    if (!formKey.currentState!.validate()) return;

    Navigator.of(context).pop(
      int.parse(controller.text.trim()),
    );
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
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => apply(),
          decoration: const InputDecoration(
            labelText: 'Seat number',
            helperText: 'Unique number from 1 to 999',
            border: OutlineInputBorder(),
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
            child: const Text('Remove seat'),
          ),
        FilledButton(
          onPressed: apply,
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
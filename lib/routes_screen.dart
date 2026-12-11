import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class RoutesScreen extends StatefulWidget {
  const RoutesScreen({super.key});

  @override
  State<RoutesScreen> createState() => _RoutesScreenState();
}

class _RoutesScreenState extends State<RoutesScreen> {
  bool loading = true;
  String? error;
  List<QueryDocumentSnapshot<Map<String, dynamic>>> routes = [];

  @override
  void initState() {
    super.initState();
    loadRoutes();
  }

  Future<void> loadRoutes() async {
    setState(() {
      loading = true;
      error = null;
      routes = [];
    });

    try {
      final result = await FirebaseFirestore.instance
          .collection('routes')
          .orderBy('name')
          .get(const GetOptions(source: Source.server));

      if (!mounted) return;
      setState(() => routes = result.docs);
    } on FirebaseException catch (exception) {
      if (!mounted) return;
      setState(() {
        error = 'Could not load routes (${exception.code}). '
            'Check your connection and Firestore rules.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => error = 'Could not load routes. Please retry.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> addRoute() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => const AddRouteScreen(),
      ),
    );

    if (mounted) await loadRoutes();
  }

  String formatOffset(int index, List<int>? offsets) {
    if (offsets != null && index < offsets.length) {
      final mins = offsets[index];
      if (mins == 0) return 'Departure point (+0 min)';
      final h = mins ~/ 60;
      final m = mins % 60;
      final label = h == 0
          ? '+$m min after departure'
          : m == 0
              ? '+${h}h after departure'
              : '+${h}h ${m}m after departure';
      return label;
    }
    return index == 0
        ? 'Departure place'
        : 'Intermediate / arrival stop (est. time not set)';
  }

  List<int>? parseSavedOffsets(Map<String, dynamic> route, int stopCount) {
    final raw = route['stopOffsets'];
    if (raw is! List || raw.length != stopCount) return null;
    if (raw.any((v) => v is! int || v < 0 || v > 2880)) return null;
    return List<int>.from(raw);
  }

  Future<void> editStopOffsets(
      QueryDocumentSnapshot<Map<String, dynamic>> doc) async {
    final route = doc.data();
    final stops = List<String>.from(route['stops'] as List);
    final existing = parseSavedOffsets(route, stops.length);
    final controllers = List.generate(
      stops.length,
      (i) => TextEditingController(
        text: existing != null ? '${existing[i]}' : (i == 0 ? '0' : ''),
      ),
    );
    String? dialogError;
    bool saving = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Estimated stand times'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enter how many minutes after departure the bus usually '
                    'passes each stand on "${route['name']}".',
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < stops.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${i + 1}. ${stops[i]}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 115,
                            child: TextField(
                              controller: controllers[i],
                              enabled: !saving,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: '+ mins',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (dialogError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      dialogError!,
                      style:
                          TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final parsed = <int>[];
                      for (var i = 0; i < stops.length; i++) {
                        final raw = controllers[i].text.trim();
                        final v = int.tryParse(raw);
                        if (v == null || v < 0 || v > 2880) {
                          setDialogState(() => dialogError =
                              'Enter whole minutes (0 to 2880) for "${stops[i]}".');
                          return;
                        }
                        parsed.add(v);
                      }
                      final user = FirebaseAuth.instance.currentUser;
                      if (user == null) {
                        setDialogState(
                            () => dialogError = 'Please sign in again.');
                        return;
                      }
                      setDialogState(() {
                        saving = true;
                        dialogError = null;
                      });
                      try {
                        await doc.reference.update({
                          'stopOffsets': parsed,
                          'updatedBy': user.uid,
                          'updatedAt': FieldValue.serverTimestamp(),
                        });
                        if (ctx.mounted) Navigator.of(ctx).pop(true);
                      } on FirebaseException catch (e) {
                        setDialogState(() {
                          saving = false;
                          dialogError =
                              'Could not save stand times (${e.code}).';
                        });
                      } catch (_) {
                        setDialogState(() {
                          saving = false;
                          dialogError = 'Could not save stand times.';
                        });
                      }
                    },
              child: Text(saving ? 'Saving…' : 'Save stand times'),
            ),
          ],
        ),
      ),
    );
    for (final c in controllers) {
      c.dispose();
    }
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Estimated stand times saved.')),
      );
      await loadRoutes();
    }
  }

  void showRoute(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final route = doc.data();
    final stops = List<String>.from(route['stops'] as List);
    final offsets = parseSavedOffsets(route, stops.length);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * 0.72,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text(
                route['name'] as String,
                style: Theme.of(sheetContext).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text('Stops in travel order'),
              const SizedBox(height: 16),
              for (int index = 0; index < stops.length; index++)
                ListTile(
                  leading: CircleAvatar(
                    child: Text('${index + 1}'),
                  ),
                  title: Text(stops[index]),
                  subtitle: Text(
                    offsets != null
                        ? formatOffset(index, offsets)
                        : (index == 0
                            ? 'Departure place'
                            : index == stops.length - 1
                                ? 'Destination'
                                : 'Intermediate stop'),
                  ),
                ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () {
                  Navigator.of(sheetContext).pop();
                  editStopOffsets(doc);
                },
                icon: const Icon(Icons.schedule_outlined),
                label: Text(
                  offsets == null
                      ? 'Set estimated stand times'
                      : 'Edit estimated stand times',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Estimated stand times automatically calculate when the bus '
                'will pass each stand when booking seats on new trips.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildContent() {
    if (loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: loadRoutes,
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (routes.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.route_outlined, size: 64),
              SizedBox(height: 16),
              Text('No routes yet', style: TextStyle(fontSize: 22)),
              SizedBox(height: 8),
              Text(
                'Add the departure place, intermediate stops, '
                'and destination in travel order.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: routes.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final route = routes[index].data();
        final stops = List<String>.from(route['stops'] as List);

        return Card(
          elevation: 0,
          child: ListTile(
            contentPadding: const EdgeInsets.all(16),
            leading: const CircleAvatar(
              child: Icon(Icons.route_outlined),
            ),
            title: Text(
              route['name'] as String,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              '${stops.first} → ${stops.last}\n'
              '${stops.length} stops',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showRoute(routes[index]),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Routes & Stops'),
        actions: [
          IconButton(
            onPressed: loading ? null : loadRoutes,
            tooltip: 'Refresh routes',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: buildContent(),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: loading || error != null ? null : addRoute,
        icon: const Icon(Icons.add),
        label: const Text('Add route'),
      ),
    );
  }
}

class AddRouteScreen extends StatefulWidget {
  const AddRouteScreen({super.key});

  @override
  State<AddRouteScreen> createState() => _AddRouteScreenState();
}

class _AddRouteScreenState extends State<AddRouteScreen> {
  final formKey = GlobalKey<FormState>();
  final nameController = TextEditingController();
  final stopsController = TextEditingController();

  // Reused for retries, preventing a duplicate after an uncertain response.
  final routeRef = FirebaseFirestore.instance.collection('routes').doc();

  bool saving = false;
  String? error;

  Map<String, dynamic>? pendingPayload;

  List<String> parseStops() {
    return stopsController.text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  String normalizedStop(String stop) {
    return stop.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  @override
  void dispose() {
    nameController.dispose();
    stopsController.dispose();
    super.dispose();
  }

  Future<void> saveRoute() async {
    if (saving) return;

    if (pendingPayload == null && !formKey.currentState!.validate()) {
      return;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      setState(() => error = 'Please sign in again.');
      return;
    }

    pendingPayload ??= {
      'name': nameController.text.trim(),
      'stops': parseStops(),
      'active': true,
      'createdBy': user.uid,
    };

    final payload = pendingPayload!;

    setState(() {
      saving = true;
      error = null;
    });

    try {
      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(routeRef);

        if (existing.exists) {
          final data = existing.data()!;
          final savedStops = List<String>.from(data['stops'] as List);
          final expectedStops = List<String>.from(payload['stops'] as List);

          final sameStops = savedStops.length == expectedStops.length &&
              List.generate(
                savedStops.length,
                (index) => savedStops[index] == expectedStops[index],
              ).every((matches) => matches);

          if (data['createdBy'] != payload['createdBy'] ||
              data['name'] != payload['name'] ||
              !sameStops) {
            throw StateError('The saved route differs. Return to the list.');
          }

          // A prior attempt already saved this exact route.
          return;
        }

        transaction.set(routeRef, {
          ...payload,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      if (!mounted) return;

      setState(() => saving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Route saved.')),
      );

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(true);
      });
    } catch (exception) {
      if (!mounted) return;

      setState(() {
        saving = false;
        error = exception is StateError
            ? exception.message
            : 'Saving could not be confirmed'
                '${exception is FirebaseException ? " (${exception.code})" : ""}. '
                'Press Retry save, or return to the list and refresh. '
                'The form is locked to prevent changing an uncertain save.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = saving || pendingPayload != null;

    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Add route')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Form(
              key: formKey,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text(
                    'Create one direction at a time. '
                    'Create a separate route for the return journey.',
                  ),
                  const SizedBox(height: 24),
                  TextFormField(
                    controller: nameController,
                    enabled: !locked,
                    maxLength: 100,
                    decoration: const InputDecoration(
                      labelText: 'Route name',
                      hintText: 'A clear name staff can recognize',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final name = (value ?? '').trim();
                      if (name.isEmpty || name.length > 100) {
                        return 'Enter a name of 1–100 characters';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: stopsController,
                    enabled: !locked,
                    minLines: 6,
                    maxLines: 12,
                    keyboardType: TextInputType.multiline,
                    decoration: const InputDecoration(
                      labelText: 'Stops in travel order',
                      alignLabelWithHint: true,
                      helperText:
                          'One stop per line. First = origin; last = destination.',
                      border: OutlineInputBorder(),
                    ),
                    validator: (_) {
                      final stops = parseStops();

                      if (stops.length < 2 || stops.length > 12) {
                        return 'Enter between 2 and 12 stops';
                      }

                      if (stops.any((stop) => stop.length > 100)) {
                        return 'Each stop must be 100 characters or fewer';
                      }

                      final unique = stops.map(normalizedStop).toSet();

                      if (unique.length != stops.length) {
                        return 'Use distinct stop names or specify the location';
                      }

                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Include the actual boarding locations. '
                    'Times and fares belong to trips, not this route.',
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: saving ? null : saveRoute,
                    icon: const Icon(Icons.save_outlined),
                    label: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        saving
                            ? 'Saving…'
                            : pendingPayload != null
                                ? 'Retry save'
                                : 'Save route',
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
}
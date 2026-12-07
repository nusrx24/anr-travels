import 'fleet/maintenance_screen.dart';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'seat_layout_screen.dart';

class BusProfile {
  const BusProfile({
    required this.registration,
    required this.name,
    required this.isAc,
    required this.seatCount,
  });

  final String registration;
  final String name;
  final bool isAc;
  final int seatCount;
}

class BusesScreen extends StatefulWidget {
  const BusesScreen({
    super.key,
    required this.buses,
  });

  final List<BusProfile> buses;

  @override
  State<BusesScreen> createState() => _BusesScreenState();
}

class _BusesScreenState extends State<BusesScreen> {
  bool loading = true;
  bool saving = false;
  String? loadError;

  @override
  void initState() {
    super.initState();
    loadBuses();
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> loadBuses() async {
    setState(() {
      loading = true;
      loadError = null;
      widget.buses.clear();
    });

    try {
      final result = await FirebaseFirestore.instance
          .collection('buses')
          .orderBy('registration')
          .get(const GetOptions(source: Source.server));

      final loaded = result.docs.map((document) {
        final data = document.data();

        return BusProfile(
          registration: data['registration'] as String,
          name: data['name'] as String,
          isAc: data['isAc'] as bool,
          seatCount: data['seatCount'] as int,
        );
      }).toList();

      if (!mounted) return;

      setState(() {
        widget.buses
          ..clear()
          ..addAll(loaded);
      });
    } on FirebaseException catch (error) {
      if (!mounted) return;

      setState(() {
        loadError = 'Could not load buses (${error.code}). '
            'Check your connection and owner permissions.';
      });
    } catch (_) {
      if (!mounted) return;

      setState(() {
        loadError = 'Could not read bus records. '
            'Check the saved fields and try again.';
      });
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> addBus() async {
    if (loading || saving || loadError != null) return;

    setState(() => saving = true);

    try {
      final bus = await Navigator.of(context).push<BusProfile>(
        MaterialPageRoute(
          builder: (_) => AddBusScreen(
            existingRegistrations:
                widget.buses.map((bus) => bus.registration).toList(),
          ),
        ),
      );

      if (!mounted || bus == null) return;

      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw StateError('Please sign in again.');
      }

      final busId = bus.registration
          .toUpperCase()
          .replaceAll(RegExp(r'[^A-Z0-9]'), '');

      final reference =
          FirebaseFirestore.instance.collection('buses').doc(busId);

      await FirebaseFirestore.instance.runTransaction((transaction) async {
        final existing = await transaction.get(reference);

        if (existing.exists) {
          throw StateError(
            'This registration already exists. Refresh the list.',
          );
        }

        transaction.set(reference, {
          'registration': bus.registration.trim().toUpperCase(),
          'name': bus.name.trim(),
          'isAc': bus.isAc,
          'seatCount': bus.seatCount,
          'createdBy': user.uid,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });

      if (!mounted) return;

      showMessage('Bus saved to the database.');
      await loadBuses();
    } on StateError catch (error) {
      showMessage(error.message);
    } on FirebaseException catch (error) {
      showMessage(
        'Could not confirm saving (${error.code}). '
        'Refresh the list before trying again.',
      );
    } catch (_) {
      showMessage(
        'Could not confirm saving. Refresh the list before trying again.',
      );
    } finally {
      if (mounted) {
        setState(() => saving = false);
      }
    }
  }

  Future<void> showBus(BusProfile bus) async {
    final openEditor = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                bus.name,
                style: Theme.of(sheetContext).textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.directions_bus_outlined),
                title: Text(bus.registration),
                subtitle: const Text('Registration number'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  bus.isAc ? Icons.ac_unit : Icons.air,
                ),
                title: Text(bus.isAc ? 'AC' : 'Non-AC'),
                subtitle: const Text('Bus category'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_seat_outlined),
                title: Text(
                  '${bus.seatCount} passenger '
                  '${bus.seatCount == 1 ? "seat" : "seats"}',
                ),
                subtitle: const Text('Saved seat count'),
              ),
              const SizedBox(height: 20),
              if (!bus.isAc) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit seat layout'),
                    onPressed: () {
                      Navigator.of(sheetContext).pop(true);
                    },
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Save the layout as a draft. '
                  'Verification is required before bookings.',
                ),
              ] else
                const Text(
                  'An AC layout editor will be added separately. '
                  'Your bus profile is saved.',
                ),
            ],
          ),
        ),
      ),
    );

    if (!mounted || openEditor != true) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SeatLayoutScreen(
          busName: bus.name,
          registration: bus.registration,
          currentSeatCount: bus.seatCount,
        ),
      ),
    );
  }

  Widget buildBusList() {
    if (loading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    if (loadError != null) {
      return Center(
        child: FilledButton(
          onPressed: loadBuses,
          child: const Text('Retry loading buses'),
        ),
      );
    }

    if (widget.buses.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.directions_bus_outlined,
                size: 64,
              ),
              SizedBox(height: 16),
              Text(
                'Add your first bus',
                style: TextStyle(fontSize: 22),
              ),
              SizedBox(height: 8),
              Text(
                'Enter its registration, category, '
                'and passenger seat count.',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: widget.buses.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final bus = widget.buses[index];

        final busId = bus.registration.toUpperCase()
            .replaceAll(RegExp(r'[^A-Z0-9]'), '');
        return Card(
          elevation: 0,
          child: Column(children: [ListTile(
            contentPadding: const EdgeInsets.all(16),
            leading: CircleAvatar(
              child: Icon(
                bus.isAc ? Icons.ac_unit : Icons.directions_bus,
              ),
            ),
            title: Text(
              bus.name,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              '${bus.registration}\n'
              '${bus.isAc ? "AC" : "Non-AC"} · '
              '${bus.seatCount} ${bus.seatCount == 1 ? "seat" : "seats"}\n'
              'Layout verification pending',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showBus(bus),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MaintenanceScreen(busId: busId,
                        registration: bus.registration))),
                icon: const Icon(Icons.build_outlined),
                label: const Text('Maintenance & availability'),
              ),
            ),
          ),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = loading
        ? 'Loading buses…'
        : saving
            ? 'Adding bus—waiting for completion…'
            : loadError ??
                'Bus profiles are saved online. Refresh to get updates.';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Buses & Seats'),
        actions: [
          IconButton(
            onPressed: loading || saving ? null : loadBuses,
            tooltip: 'Refresh buses',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed:
            loading || saving || loadError != null ? null : addBus,
        icon: const Icon(Icons.add),
        label: Text(saving ? 'Please wait…' : 'Add bus'),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: Theme.of(context).colorScheme.secondaryContainer,
            child: Text(status),
          ),
          Expanded(
            child: buildBusList(),
          ),
        ],
      ),
    );
  }
}

class AddBusScreen extends StatefulWidget {
  const AddBusScreen({
    super.key,
    required this.existingRegistrations,
  });

  final List<String> existingRegistrations;

  @override
  State<AddBusScreen> createState() => _AddBusScreenState();
}

class _AddBusScreenState extends State<AddBusScreen> {
  final formKey = GlobalKey<FormState>();
  final registrationController = TextEditingController();
  final nameController = TextEditingController();
  final seatsController = TextEditingController();

  bool isAc = false;
  bool submitted = false;

  String normalizeRegistration(String value) {
    return value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  }

  @override
  void dispose() {
    registrationController.dispose();
    nameController.dispose();
    seatsController.dispose();
    super.dispose();
  }

  void saveBus() {
    if (submitted || !formKey.currentState!.validate()) return;

    submitted = true;

    Navigator.of(context).pop(
      BusProfile(
        registration: registrationController.text.trim().toUpperCase(),
        name: nameController.text.trim(),
        isAc: isAc,
        seatCount: int.parse(seatsController.text.trim()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Add bus'),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Form(
            key: formKey,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  'Bus profile',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Use the actual bus details. Seat positions '
                  'will be configured separately.',
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: registrationController,
                  maxLength: 40,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Registration number',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.pin_outlined),
                  ),
                  validator: (value) {
                    final text = (value ?? '').trim();
                    final normalized = normalizeRegistration(text);

                    if (normalized.isEmpty) {
                      return 'Enter the registration number';
                    }

                    if (text.length > 40) {
                      return 'Use at most 40 characters';
                    }

                    final duplicate = widget.existingRegistrations.any(
                      (registration) =>
                          normalizeRegistration(registration) == normalized,
                    );

                    if (duplicate) {
                      return 'This bus registration already exists';
                    }

                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: nameController,
                  maxLength: 100,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Bus display name',
                    hintText: 'A name staff can recognize',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.directions_bus_outlined),
                  ),
                  validator: (value) {
                    final name = (value ?? '').trim();

                    if (name.isEmpty) {
                      return 'Enter a display name';
                    }

                    if (name.length > 100) {
                      return 'Use at most 100 characters';
                    }

                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: seatsController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Passenger seat count',
                    helperText: 'Exclude the driver’s seat',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.event_seat_outlined),
                  ),
                  validator: (value) {
                    final count = int.tryParse((value ?? '').trim());

                    if (count == null || count < 1 || count > 100) {
                      return 'Enter a seat count between 1 and 100';
                    }

                    return null;
                  },
                ),
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  child: SwitchListTile(
                    title: const Text('Air conditioning'),
                    subtitle: Text(isAc ? 'AC bus' : 'Non-AC bus'),
                    value: isAc,
                    onChanged: (value) {
                      setState(() => isAc = value);
                    },
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: saveBus,
                  icon: const Icon(Icons.add),
                  label: const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Text('Add bus'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
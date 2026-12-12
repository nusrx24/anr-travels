import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'common/anr_theme.dart';
import 'common/app_environment.dart';
import 'cancel_seats_dialog.dart';
import 'common/format.dart';
import 'common/seat_gender.dart';
import 'edit_booking_dialog.dart';
import 'models/booking.dart';
import 'passenger_list_screen.dart';
import 'payment_screen.dart';
import 'staff/staff_access.dart';
import 'fleet/maintenance_screen.dart';
import 'common/server.dart';

class BookingScreen extends StatefulWidget {
  const BookingScreen({super.key, required this.tripId});
  final String tripId;

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final customBoarding = TextEditingController();
  final customDropOff = TextEditingController();
  final notes = TextEditingController();
  final prefs = SharedPreferencesAsync();
  final selected = <int>{};

  static const _customStand = '__custom__';
  List<String> routeStops = [];
  List<int> routeStopOffsets = [];
  String? boardingStand;
  String? dropOffStand;
  DateTime? estimatedBoardingAt;
  bool boardingTimeEdited = false;

  /// Passenger gender for each selected seat (staff information only).
  final genders = SeatGenders();
  late final String uid;
  late final String storageKey;
  Set<int> reserved = {};

  /// Booked seat → gender, from the seat locks (cancelled seats have none).
  Map<int, String> reservedGender = {};
  List<int> cells = [];
  List<Booking> bookings = [];
  int unreadable = 0;
  Map<String, dynamic>? trip;
  int fareMinor = 0;
  bool loading = true;
  bool busy = false;
  bool storageReady = false;
  bool canBook = false;
  String closedReason = '';

  /// Maintenance pauses NEW bookings only; cancelling and refunds continue.
  String? bookingPause;
  String? loadError;
  String? error;
  String? receipt;

  /// The exact booking request whose result is not yet confirmed. Saved in
  /// browser storage so a refresh retries the SAME request ID and can never
  /// create a second booking.
  Map<String, dynamic>? pending;

  /// A seat cancellation whose result is unknown (lost response): retried
  /// with the same request reference, so it can never cancel twice.
  Map<String, dynamic>? seatCancelRetry;

  /// Bookings made, cancelled or paid on ANOTHER device (laptop and phone
  /// share the same data) reload this screen, so a seat taken elsewhere
  /// turns "booked" here without pressing Refresh.
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? watch;

  /// Only the newest reload may update the screen.
  int loadSeq = 0;

  DocumentReference<Map<String, dynamic>> get tripRef =>
      FirebaseFirestore.instance.collection('trips').doc(widget.tripId);

  @override
  void initState() {
    super.initState();
    uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    storageKey = 'anr_pending_booking_v1_demo_${uid}_${widget.tripId}';
    initialize();
    watch = tripRef.collection('bookings').snapshots().listen((snap) {
      // While confirming, submit() reloads itself when the server answers.
      if (!snap.metadata.isFromCache && !busy) load();
    }, onError: (_) {
      // Refresh still works; load() reports any read problem.
    });
  }

  @override
  void dispose() {
    watch?.cancel();
    name.dispose();
    phone.dispose();
    customBoarding.dispose();
    customDropOff.dispose();
    notes.dispose();
    super.dispose();
  }

  Future<void> initialize() async {
    try {
      if (uid.isEmpty) throw StateError('Not signed in.');
      final saved = await prefs.getString(storageKey);
      if (saved != null) {
        final data = Map<String, dynamic>.from(jsonDecode(saved) as Map);
        final seats = data['seats'];
        if (data['tripId'] != widget.tripId ||
            data['requestId'] is! String ||
            data['passengerName'] is! String ||
            data['phone'] is! String ||
            seats is! List || seats.any((n) => n is! int)) {
          throw StateError('Saved booking request is invalid.');
        }
        // Requests saved before gender existed have none ("Not specified").
        genders.restore(data['seatGenders'], List<int>.from(seats));
        pending = data;
        name.text = data['passengerName'] as String;
        phone.text = data['phone'] as String;
        if (data['boardingPoint'] is String) {
          boardingStand = _customStand;
          customBoarding.text = data['boardingPoint'] as String;
        }
        if (data['boardingTimeMs'] is int) {
          estimatedBoardingAt =
              DateTime.fromMillisecondsSinceEpoch(data['boardingTimeMs'] as int);
          boardingTimeEdited = true;
        }
        if (data['dropOffPoint'] is String) {
          dropOffStand = _customStand;
          customDropOff.text = data['dropOffPoint'] as String;
        }
        if (data['notes'] is String) {
          notes.text = data['notes'] as String;
        }
        selected
          ..clear()
          ..addAll(List<int>.from(seats));
        error = 'A booking for ${data['passengerName']} was not confirmed '
            'before the page closed. Press "Retry same booking" to check it '
            'safely. Do not enter it again.';
      }
      storageReady = true;
    } catch (_) {
      error = 'Could not restore an unfinished booking from this browser. '
          'Check the saved bookings below before entering it again.';
    }
    await load();
  }

  Future<void> load() async {
    if (!mounted) return;
    final seq = ++loadSeq;
    setState(() => loading = true);
    try {
      const source = GetOptions(source: Source.server);
      final t = (await tripRef.get(source)).data();
      if (t == null) throw StateError('Trip not found.');
      final layout = t['layout'];
      if (layout is! Map || layout['columns'] != 6 ||
          layout['cells'] is! List) {
        throw StateError('Trip layout is invalid.');
      }
      final grid = List<int>.from(layout['cells'] as List);
      if (grid.isEmpty || grid.length > 180 || grid.length % 6 != 0) {
        throw StateError('Trip layout is invalid.');
      }
      final occupied =
          await tripRef.collection('seat_reservations').get(source);
      // One trip holds at most one booking per seat plus its cancellations,
      // so this per-trip read is naturally bounded.
      final saved = await tripRef.collection('bookings').get(source);
      final parsed = <Booking>[];
      var bad = 0;
      for (final doc in saved.docs) {
        try {
          parsed.add(Booking.fromSnapshot(doc));
        } on FormatException {
          bad++;
        }
      }
      parsed.sort((a, b) {
        if (a.isCancelled != b.isCancelled) return a.isCancelled ? 1 : -1;
        final at = (a.isCancelled ? a.cancelledAt : a.createdAt);
        final bt = (b.isCancelled ? b.cancelledAt : b.createdAt);
        final order = (bt?.millisecondsSinceEpoch ?? 0)
            .compareTo(at?.millisecondsSinceEpoch ?? 0);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
      final departure = t['departureAt'];
      final departed = departure is! Timestamp ||
          !departure.toDate().isAfter(DateTime.now());
      final reason = !operationsEnabled
          ? 'Bookings are not available in this version.'
          : t['status'] != 'open' || !belongsHere(t['testOnly'])
              ? 'This trip is not open for bookings.'
              : departed
                  ? 'This trip has departed. New bookings and '
                      'cancellations are closed.'
                  : '';
      final pause = await maintenanceHoldReason(t);
      final routeMap = t['route'] is Map ? t['route'] as Map : const {};
      final stops = routeMap['stops'] is List
          ? (routeMap['stops'] as List).whereType<String>().toList()
          : <String>[];
      final rawOffsets = routeMap['stopOffsets'];
      final offsets = rawOffsets is List &&
              rawOffsets.length == stops.length &&
              rawOffsets.every((m) => m is int && m >= 0 && m <= 2880)
          ? List<int>.from(rawOffsets)
          : <int>[];
      if (!mounted || seq != loadSeq) return;
      setState(() {
        loadError = null;
        bookingPause = pause;
        trip = t;
        routeStops = stops;
        routeStopOffsets = offsets;
        if (pending == null && stops.isNotEmpty) {
          if (boardingStand == null) {
            boardingStand = stops.first;
            estimatedBoardingAt = computeStandTime(t, 0, offsets);
            boardingTimeEdited = false;
          }
          dropOffStand ??= stops.last;
        }
        cells = grid;
        fareMinor = t['fareMinor'] as int;
        reserved = occupied.docs.map((d) => d['seatNumber'] as int).toSet();
        reservedGender = {
          for (final d in occupied.docs)
            d['seatNumber'] as int: seatGenderOf(d.data()['gender']),
        };
        bookings = parsed;
        unreadable = bad;
        closedReason = reason;
        canBook = reason.isEmpty;
        if (pending == null) {
          final taken = selected.intersection(reserved).toList()..sort();
          if (taken.isNotEmpty) {
            selected.removeAll(taken);
            taken.forEach(genders.forget);
            final list = taken.map((n) => n.toString().padLeft(2, '0'))
                .join(', ');
            error = taken.length == 1
                ? 'Seat $list has just been booked elsewhere and was '
                    'removed from your selection.'
                : 'Seats $list have just been booked elsewhere and were '
                    'removed from your selection.';
          }
        }
      });
    } catch (e) {
      if (mounted && seq == loadSeq) {
        setState(() => loadError = 'Could not load the latest bookings. '
            'Check your connection and permissions, then press Refresh. ($e)');
      }
    } finally {
      if (mounted && seq == loadSeq) setState(() => loading = false);
    }
  }

  DateTime? computeStandTime(
      Map<String, dynamic>? t, int stopIndex, List<int> offsets) {
    final dep = t?['departureAt'];
    if (dep is! Timestamp) return null;
    final mins =
        stopIndex >= 0 && stopIndex < offsets.length ? offsets[stopIndex] : 0;
    return dep.toDate().add(Duration(minutes: mins));
  }

  String? get resolvedBoardingPoint {
    if (boardingStand == _customStand) {
      final v = customBoarding.text.trim();
      return v.isEmpty ? null : v;
    }
    return boardingStand;
  }

  String? get resolvedDropOffPoint {
    if (dropOffStand == _customStand) {
      final v = customDropOff.text.trim();
      return v.isEmpty ? null : v;
    }
    return dropOffStand;
  }

  Future<void> pickBoardingTime() async {
    final dep = trip?['departureAt'];
    final base = estimatedBoardingAt ??
        (dep is Timestamp ? dep.toDate() : DateTime.now());
    final sl = toSriLanka(base);
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: DateTime(sl.year, sl.month, sl.day),
      firstDate: DateTime(sl.year, sl.month, sl.day)
          .subtract(const Duration(days: 1)),
      lastDate:
          DateTime(sl.year, sl.month, sl.day).add(const Duration(days: 3)),
      helpText: 'Estimated boarding date (Sri Lanka)',
    );
    if (pickedDate == null || !mounted) return;
    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: sl.hour, minute: sl.minute),
      helpText: 'Estimated time bus passes stand (Sri Lanka)',
    );
    if (pickedTime == null || !mounted) return;
    setState(() {
      estimatedBoardingAt = fromSriLanka(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
      boardingTimeEdited = true;
    });
  }

  Future<void> clearPending() async {
    pending = null;
    await prefs.remove(storageKey);
  }

  Future<void> submit() async {
    if (busy || !operationsEnabled || !storageReady) return;
    if (pending == null && !canCreate(context)) return;
    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      setState(() => error = 'Your login changed. Reopen this screen.');
      return;
    }
    if (pending == null) {
      final normalized = phone.text.replaceAll(RegExp(r'[\s()-]'), '');
      if (selected.isEmpty || name.text.trim().isEmpty ||
          name.text.trim().length > 100 ||
          !RegExp(r'^(0[0-9]{9}|\+94[0-9]{9})$').hasMatch(normalized)) {
        setState(() => error = 'Select seats, enter a name, and a phone '
            'number such as 0771234567.');
        return;
      }
      final bPoint = resolvedBoardingPoint;
      final dPoint = resolvedDropOffPoint;
      final noteText = notes.text.trim();
      pending = {
        'tripId': widget.tripId,
        'requestId': tripRef.collection('bookings').doc().id,
        'passengerName': name.text.trim(),
        'phone': normalized,
        'seats': selected.toList()..sort(),
        // Each value stays with its own seat number.
        'seatGenders': genders.forSeats(selected.toList()..sort()),
        'boardingPoint': ?bPoint,
        if (estimatedBoardingAt != null)
          'boardingTimeMs': estimatedBoardingAt!.millisecondsSinceEpoch,
        'dropOffPoint': ?dPoint,
        if (noteText.isNotEmpty) 'notes': noteText,
      };
    }
    setState(() { busy = true; error = null; receipt = null; });
    try {
      // Save the exact request BEFORE calling the server.
      await prefs.setString(storageKey, jsonEncode(pending));
      final result = await serverAction('bookSeats').call(pending);
      final data = Map<String, dynamic>.from(result.data as Map);
      final bookingId = data['bookingId'] as String;
      await clearPending();
      if (!mounted) return;
      setState(() {
        receipt = 'Booking confirmed for ${name.text.trim()}. '
            'Reference ${bookingId.substring(bookingId.length - 6)
                .toUpperCase()}. '
            'Total ${formatMoney((data['totalMinor'] as num).toInt())}, '
            'nothing received yet. A confirmation text message was queued; '
            'its status is in the booking details.';
        selected.clear();
        genders.clear();
        name.clear();
        phone.clear();
        customBoarding.clear();
        customDropOff.clear();
        notes.clear();
        if (routeStops.isNotEmpty) {
          boardingStand = routeStops.first;
          dropOffStand = routeStops.last;
          estimatedBoardingAt = computeStandTime(trip, 0, routeStopOffsets);
        } else {
          boardingStand = null;
          dropOffStand = null;
          estimatedBoardingAt = null;
        }
        boardingTimeEdited = false;
      });
      await load();
    } on FirebaseFunctionsException catch (e) {
      // Debug builds only: the technical reason, for diagnosing devices.
      assert(() {
        debugPrint('bookSeats failed: ${e.code} ${e.message} ${e.details}');
        return true;
      }());
      // Explicit rejections mean nothing was saved, so editing can resume.
      // Transport/internal errors keep the SAME request ID for a safe retry.
      final rejected = {
        'invalid-argument', 'already-exists', 'permission-denied',
        'unauthenticated', 'failed-precondition', 'not-found',
      }.contains(e.code);
      if (rejected) {
        try {
          await clearPending();
        } catch (_) {
          // Keep the frozen request if local cleanup could not be confirmed.
        }
      }
      await load();
      if (!mounted) return;
      setState(() => error = rejected
          ? 'Not booked: ${e.message ?? 'rejected by the server'} '
              '(${e.code})'
          : 'Result unknown. Press "Retry same booking" to check safely. '
              'Do not enter a second booking. (${e.code})');
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Result unknown. Press "Retry same booking" '
            'to check safely. Do not enter a second booking.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Cancel SOME seats: choose, review the summary, confirm. Choosing every
  /// seat runs the usual full cancellation instead.
  Future<void> cancelSeats(Booking booking) async {
    if (busy || pending != null || !canBook) return;
    final choice = await showDialog<SeatCancellationChoice>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SeatCancellationDialog(booking: booking),
    );
    if (choice == null || !mounted) return;
    if (choice.wholeBooking) {
      await cancelBooking(booking);
      return;
    }
    await sendSeatCancellation({
      'tripId': widget.tripId,
      'bookingId': booking.id,
      // One reference per confirmed request: a retry never cancels twice.
      'requestId': tripRef.collection('bookings').doc().id,
      'seats': choice.seats,
      // What staff reviewed; the server refuses if either changed.
      'expectedSeats': booking.seats,
      'expectedPaidMinor': booking.paidMinor,
      'reason': choice.reason,
    });
  }

  Future<void> sendSeatCancellation(Map<String, dynamic> request) async {
    setState(() { busy = true; error = null; receipt = null; });
    try {
      final result = await serverAction('cancelSeats').call(request);
      final data = Map<String, dynamic>.from(result.data as Map);
      seatCancelRetry = null;
      final seats = List<int>.from(data['seats'] as List);
      final kept = List<int>.from(data['seatsKept'] as List);
      if (!mounted) return;
      setState(() => receipt = data['alreadyCancelled'] == true
          ? 'Those seats were already cancelled. Nothing changed.'
          : 'Seats ${seats.join(', ')} cancelled and released. Still '
              'booked: ${kept.join(', ')}. New total '
              '${formatMoney((data['totalMinorAfter'] as num).toInt())}.');
      await load();
    } on FirebaseFunctionsException catch (e) {
      final rejected = {
        'invalid-argument', 'already-exists', 'permission-denied',
        'unauthenticated', 'failed-precondition', 'not-found',
      }.contains(e.code);
      seatCancelRetry = rejected ? null : request;
      await load();
      if (!mounted) return;
      setState(() => error = rejected
          ? 'Seats not cancelled: ${e.message ?? 'rejected'} (${e.code})'
          : 'Result unknown. Press "Retry seat cancellation" to check it '
              'safely; it never cancels twice. (${e.code})');
    } catch (_) {
      seatCancelRetry = request;
      if (mounted) {
        setState(() => error = 'Result unknown. Press "Retry seat '
            'cancellation" to check it safely; it never cancels twice.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> cancelBooking(Booking booking) async {
    if (busy || pending != null || !canBook) return;
    final reasonController = TextEditingController();
    String? reason;
    try {
      reason = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cancel this entire booking?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Passenger: ${booking.passengerName}\n'
                'Seats: ${booking.seats.join(', ')}\n\n'
                'All seats in this booking become available immediately. '
                'The booking stays in history.\n\n'
                '${booking.paidMinor > 0
                    ? 'No cancellation fee. Full refund due: '
                        '${formatMoney(booking.paidMinor)} (everything '
                        'received)'
                        '${booking.refundedMinor > 0 ? '; '
                            '${formatMoney(booking.refundedMinor)} was '
                            'already returned, so '
                            '${formatMoney(booking.paidMinor -
                                booking.refundedMinor)} is still to '
                            'return' : ''}. Cancelling does not return the '
                        'money; record the refund after you return it.'
                    : 'Nothing was paid, so no refund is needed.'}'),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController, maxLength: 200,
              decoration: const InputDecoration(
                  labelText: 'Cancellation reason (required)'),
            ),
          ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Keep booking'),
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: reasonController,
              builder: (_, value, child) => FilledButton(
                onPressed: value.text.trim().isEmpty ? null : () =>
                    Navigator.pop(dialogContext, value.text.trim()),
                child: const Text('Cancel entire booking'),
              ),
            ),
          ],
        ),
      );
    } finally {
      // Wait until the dialog's closing animation no longer uses its field.
      Future<void>.delayed(const Duration(seconds: 1),
          reasonController.dispose);
    }
    if (!mounted || reason == null) return;
    setState(() { busy = true; error = null; receipt = null; });
    try {
      final result = await serverAction('cancelBooking').call({
            'tripId': widget.tripId,
            'bookingId': booking.id,
            'reason': reason,
            'expectedPaidMinor': booking.paidMinor,
          });
      final data = Map<String, dynamic>.from(result.data as Map);
      if (!mounted) return;
      await load();
      final due = (data['refundDueMinor'] as num?)?.toInt() ?? 0;
      if (mounted) {
        setState(() => receipt = data['alreadyCancelled'] == true
            ? 'This booking was already cancelled. Nothing changed.'
            : 'Booking for ${booking.passengerName} cancelled. Its seats are '
                'available again. ${due > 0
                    ? 'Refund pending: return ${formatMoney(due)}, then '
                        'press "Payments & record refund" on its card.'
                    : 'No refund needed.'}');
      }
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = 'Cancellation not confirmed: '
            '${e.message ?? 'no details'} (${e.code}). Check the booking '
            'status below. If it is still confirmed, you may retry safely.');
      }
    } catch (_) {
      if (!mounted) return;
      await load();
      if (mounted) {
        setState(() => error = 'Cancellation result unknown. Check the '
            'booking status below. If it is still confirmed, retry safely.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openPayments(Booking booking) async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          PaymentScreen(tripId: widget.tripId, bookingId: booking.id),
    ));
    if (mounted) await load();
  }

  Future<void> openPassengerList() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PassengerListScreen(tripId: widget.tripId),
    ));
    if (mounted) await load();
  }

  Future<void> editBooking(Booking booking) async {
    if (busy || pending != null) return;
    final dep = trip?['departureAt'];
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => EditBookingDetailsDialog(
        tripId: widget.tripId,
        booking: booking,
        routeStops: routeStops,
        routeStopOffsets: routeStopOffsets,
        departureAt: dep is Timestamp ? dep : null,
      ),
    );
    if (changed == true && mounted) {
      setState(() => receipt = 'Booking details updated for ${booking.passengerName}.');
      await load();
    }
  }

  Future<void> changeSeats(Booking booking) async {
    if (busy || pending != null || !canBook) return;
    final allSeats = cells.where((n) => n > 0).toList();
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChangeBookingSeatsDialog(
        tripId: widget.tripId,
        booking: booking,
        allSeatNumbers: allSeats,
        reservedSeats: reserved,
      ),
    );
    if (changed == true && mounted) {
      setState(() => receipt = 'Seats updated for ${booking.passengerName}. '
          'An updated text message was queued.');
      await load();
    }
  }

  /// Booking is open for this trip AND this person may create bookings.
  bool canCreate(BuildContext context) => canBook && bookingPause == null &&
      StaffAccess.of(context).can(StaffAccess.createBookings);

  @override
  Widget build(BuildContext context) {
    final locked = busy || pending != null;
    final createDenied =
        StaffAccess.of(context).deny(StaffAccess.createBookings);
    final t = trip;
    final active = bookings.where((b) => b.isConfirmed).length;
    return CorbelBackdrop(
      child: PopScope(
        canPop: !busy,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const BarTitle('Passenger bookings'),
            actions: [
              FilledButton.tonalIcon(
                onPressed: busy ? null : openPassengerList,
                style: FilledButton.styleFrom(
                  backgroundColor: AnrColors.tileSky,
                  foregroundColor: AnrColors.ink,
                  minimumSize: const Size(48, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: const Text('Passenger list'),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: busy || loading ? null : load,
                icon: const Icon(Icons.refresh), tooltip: 'Refresh bookings',
              ),
            ],
          ),
          body: loading && t == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(builder: (context, box) {
                  // Desktop: seat map and passenger details side by side.
                  final wide = box.maxWidth >= 980;
                  final map = seatMapCard(locked);
                  final panel = bookingPanel(locked, createDenied);
                  final maxW = wide ? 1360.0 : 720.0;
                  return Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxW),
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                            wide ? 24 : 16, 12, wide ? 24 : 16, 40),
                        children: [
                          if (t != null) tripHeader(t),
                          const SizedBox(height: 16),
                          if (wide)
                            Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: map),
                                  const SizedBox(width: 18),
                                  SizedBox(width: 430, child: panel),
                                ])
                          else ...[
                            map,
                            const SizedBox(height: 14),
                            panel,
                          ],
                          const SizedBox(height: 26),
                          Text(
                              'Bookings on this trip: $active active, '
                              '${bookings.length - active} cancelled',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: AnrColors.navy)),
                          const SizedBox(height: 10),
                          if (unreadable > 0)
                            Text(
                                '$unreadable booking record(s) could not be '
                                'read and are not shown. Report this.',
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                          if (bookings.isEmpty) const Text('No bookings yet.'),
                          if (wide)
                            Wrap(spacing: 14, runSpacing: 12, children: [
                              for (final b in bookings)
                                SizedBox(
                                    width: ((box.maxWidth.clamp(0, 1360) -
                                                48 -
                                                14) /
                                            2)
                                        .floorToDouble(),
                                    child: bookingCard(b, locked)),
                            ])
                          else
                            for (final b in bookings) bookingCard(b, locked),
                        ],
                      ),
                    ),
                  );
                }),
        ),
      ),
    );
  }

  /// Route, departure, bus and fare on a Deep Ocean Corbel card.
  Widget tripHeader(Map<String, dynamic> t) {
    final route = t['route'] is Map ? t['route'] as Map : const {};
    final bus = t['bus'] is Map ? t['bus'] as Map : const {};
    final total = cells.where((n) => n > 0).length;
    final available = total - reserved.length;
    const light = TextStyle(color: Color(0xFFD6E6F4));
    return CorbelTile(
      color: AnrColors.ocean,
      dark: true,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${route['name'] ?? 'Route'}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Departs ${formatTimestamp(t['departureAt'])} '
                      '(Sri Lankan time)',
                      style: light,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${bus['registration'] ?? ''} · '
                      '${bus['isAc'] == true ? 'AC' : 'Non-AC'} · '
                      'Fare ${formatMoney(fareMinor)} per seat',
                      style: light,
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0x22FFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x33FFFFFF)),
                ),
                child: Text(
                  '$available / $total seats free',
                  style: const TextStyle(
                    color: AnrColors.tileMint,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
          if (total > 0) ...[
            const SizedBox(height: 14),
            ExcludeSemantics(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: (total - available) / total,
                  minHeight: 7,
                  color: AnrColors.tileSky,
                  backgroundColor: const Color(0x28FFFFFF),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Luxury top-down coach seat map inside a Corbel glass pane.
  Widget seatMapCard(bool locked) {
    final rows = cells.length ~/ 6;
    bool used(int c) => List.generate(rows, (r) => cells[r * 6 + c])
        .any((n) => n > 0);
    final usedCols = [for (var c = 0; c < 6; c++) if (used(c)) c];
    final first = usedCols.isEmpty ? 0 : usedCols.first;
    final last = usedCols.isEmpty ? 5 : usedCols.last;
    bool aisle(int c) => rows > 1 && List.generate(rows - 1,
        (r) => cells[r * 6 + c]).every((n) => n == 0);
    final availableCount =
        cells.where((n) => n > 0).length - reserved.length;
    return CorbelGlassPane(
      padding: const EdgeInsets.all(20),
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
                      'Choose seats',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: AnrColors.navy,
                          ),
                    ),
                    const Text(
                      'Tap an available seat to select, or tap a booked seat to see passenger info.',
                      style: TextStyle(color: AnrColors.muted, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              if (selected.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AnrColors.tileSky,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${selected.length} selected',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: AnrColors.ink,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const SeatLegend(),
          const SizedBox(height: 18),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F7FB),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(42),
                    bottom: Radius.circular(24),
                  ),
                  border: Border.all(
                      color: const Color(0xFF9CB4CC), width: 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x20173F5F),
                      blurRadius: 28,
                      spreadRadius: -8,
                      offset: Offset(0, 14),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    // Deep Ocean Windshield Canopy
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [AnrColors.ocean, AnrColors.navyLight],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.arrow_upward_rounded,
                                  size: 14, color: AnrColors.tileSky),
                              SizedBox(width: 5),
                              Text(
                                'FRONT · WINDSHIELD',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '$availableCount Free',
                            style: const TextStyle(
                              color: AnrColors.tileMint,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Cockpit & Entry Door Deck
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                      decoration: const BoxDecoration(
                        color: Color(0xFFE7EFF7),
                        border: Border(
                          bottom:
                              BorderSide(color: Color(0xFFD0DCE8), width: 1.2),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: const Color(0xFFC6D5E4)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.sensor_door_outlined,
                                    size: 15, color: AnrColors.ocean),
                                SizedBox(width: 4),
                                Text(
                                  'DOOR',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AnrColors.ocean,
                                    letterSpacing: 0.7,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          const DriverMarker(),
                        ],
                      ),
                    ),
                    // Coach Interior Grid
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Column(
                        children: [
                          for (var row = 0; row < rows; row++)
                            Row(
                              children: [
                                for (var col = first; col <= last; col++)
                                  Expanded(
                                    child: Container(
                                      decoration: aisle(col)
                                          ? const BoxDecoration(
                                              color: Color(0xFFE3ECF5),
                                            )
                                          : null,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 3.5, vertical: 4),
                                      child: seat(cells[row * 6 + col], locked,
                                          isAisle: aisle(col)),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    // Rear Coach Bumper
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: const BoxDecoration(
                        color: Color(0xFFE7EFF7),
                        border: Border(
                          top: BorderSide(color: Color(0xFFD0DCE8)),
                        ),
                      ),
                      child: const Center(
                        child: Text(
                          'BACK OF BUS',
                          style: TextStyle(
                            color: AnrColors.muted,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (!canBook && closedReason.isNotEmpty)
            Text(closedReason,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          if (bookingPause != null)
            Semantics(
              liveRegion: true,
              child: Text(
                bookingPause!,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// New booking: each selected seat with its passenger's gender (optional,
  /// staff information only), the contact name and phone, and Confirm.
  Widget bookingPanel(bool locked, String? createDenied) {
    final colors = Theme.of(context).colorScheme;
    final seats = selected.toList()..sort();
    return CorbelGlassPane(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('New booking', style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w800, color: AnrColors.navy)),
          const SizedBox(height: 8),
          if (canBook && createDenied != null && pending == null)
            Text('New bookings: $createDenied',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          if (canCreate(context) || pending != null) ...[
            if (seats.isEmpty)
              const Text('Tap free seats on the map to add them here.',
                  style: TextStyle(color: AnrColors.muted))
            else ...[
              const Text('Passenger gender (optional; staff information '
                  'only, never sent to the passenger):',
                  style: TextStyle(color: AnrColors.muted)),
              const SizedBox(height: 8),
              for (final n in seats) genderRow(n, locked),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: name, enabled: !locked,
              maxLength: 100,
              // Keyboard "next" goes on to the phone number.
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Passenger name'),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: phone, enabled: !locked,
              keyboardType: TextInputType.phone, maxLength: 20,
              decoration: const InputDecoration(
                labelText: 'Phone number',
                hintText: '0771234567'),
            ),
            const SizedBox(height: 8),
            if (routeStops.isNotEmpty) ...[
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: boardingStand,
                key: ValueKey('boarding-$boardingStand-${routeStops.length}'),
                decoration: const InputDecoration(
                  labelText: 'Boarding stand (staging place)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (var i = 0; i < routeStops.length; i++)
                    DropdownMenuItem(
                      value: routeStops[i],
                      child: Text(
                        routeStopOffsets.length == routeStops.length
                            ? '${routeStops[i]} (+${routeStopOffsets[i]} min)'
                            : routeStops[i],
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const DropdownMenuItem(
                    value: _customStand,
                    child: Text('Other / custom stand…'),
                  ),
                ],
                onChanged: locked
                    ? null
                    : (value) {
                        setState(() {
                          boardingStand = value;
                          if (value != null && value != _customStand) {
                            final idx = routeStops.indexOf(value);
                            estimatedBoardingAt =
                                computeStandTime(trip, idx, routeStopOffsets);
                            boardingTimeEdited = false;
                          }
                        });
                      },
              ),
              if (boardingStand == _customStand) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: customBoarding,
                  enabled: !locked,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Custom boarding stand name',
                    hintText: 'e.g. Eravur Clock Tower',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F6FA),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFD0DCEB)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.schedule_outlined,
                        size: 20, color: AnrColors.navy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Est. time bus passes stand (Sri Lanka)',
                            style: TextStyle(
                                fontSize: 12, color: AnrColors.muted),
                          ),
                          Text(
                            estimatedBoardingAt == null
                                ? 'Not set'
                                : formatSriLankaDateTime(estimatedBoardingAt!),
                            style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AnrColors.navy),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: locked ? null : pickBoardingTime,
                      child: const Text('Change'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: dropOffStand,
                key: ValueKey('dropoff-$dropOffStand-${routeStops.length}'),
                decoration: const InputDecoration(
                  labelText: 'Drop-off stand',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final stop in routeStops)
                    DropdownMenuItem(
                      value: stop,
                      child: Text(stop, overflow: TextOverflow.ellipsis),
                    ),
                  const DropdownMenuItem(
                    value: _customStand,
                    child: Text('Other / custom stand…'),
                  ),
                ],
                onChanged: locked
                    ? null
                    : (value) => setState(() => dropOffStand = value),
              ),
              if (dropOffStand == _customStand) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: customDropOff,
                  enabled: !locked,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Custom drop-off stand name',
                    hintText: 'e.g. Pettah Central Stand',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 10),
            ],
            TextField(
              controller: notes,
              enabled: !locked,
              maxLength: 300,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Staff notes (optional)',
                hintText: 'Landmark, luggage, or pickup note',
                helperText: 'Staff only — not sent to the passenger',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Text('Selected seats: ${seats.isEmpty ? 'none'
                : seats.join(', ')}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('Total: ${formatMoney(fareMinor * seats.length)} '
                '(payment is recorded separately)'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busy || !storageReady ? null : submit,
              icon: const Icon(Icons.confirmation_number),
              label: Text(busy ? 'Confirming…' :
                  pending != null ? 'Retry same booking' :
                  'Confirm booking'),
            ),
            if (!storageReady && !loading)
              const Text('Booking is disabled until this '
                  'browser\'s saved state can be checked. Reopen '
                  'this screen.'),
          ],
          for (final message in [loadError, error])
            if (message != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(message,
                    style: TextStyle(color: colors.error)),
              ),
            ],
          if (seatCancelRetry != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton.icon(
                onPressed: busy ? null
                    : () => sendSeatCancellation(seatCancelRetry!),
                icon: const Icon(Icons.refresh),
                label: const Text('Retry seat cancellation'),
              ),
            ),
          if (receipt != null) ...[
            const SizedBox(height: 12),
            // Live region: announced by screen readers and
            // visible to browser automation (SelectableText is not).
            Semantics(
              liveRegion: true,
              child: Text(receipt!,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
        ]),
    );
  }

  /// "Seat 09" and Not specified / Male / Female for that seat only. The
  /// choices wrap on small phones and large text sizes.
  Widget genderRow(int seat, bool locked) {
    final label = seat.toString().padLeft(2, '0');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        container: true,
        label: 'Passenger gender for seat $label',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Seat $label', style: const TextStyle(
              fontWeight: FontWeight.w800, color: AnrColors.navy)),
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final g in seatGenderValues)
              ChoiceChip(
                label: Text(seatGenderLabel(g)),
                // Compact enough for one line on a phone; the check mark
                // shows the choice (not colour alone).
                padding: const EdgeInsets.symmetric(horizontal: 2,
                    vertical: 6),
                labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                selected: genders.of(seat) == g,
                selectedColor: AnrColors.cyan,
                labelStyle: TextStyle(color: AnrColors.navy,
                    fontWeight: genders.of(seat) == g
                        ? FontWeight.w800 : FontWeight.w600),
                onSelected: locked ? null : (_) =>
                    setState(() => genders.set(seat, g)),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget bookingCard(Booking b, bool locked) {
    final colors = Theme.of(context).colorScheme;
    final cancelBlocked = pending != null
        ? 'Finish the unconfirmed booking above first.'
        : !canBook
            ? 'Cancellation closed: $closedReason'
            : StaffAccess.of(context).deny(StaffAccess.cancelBookings);
    final anyGender = b.seats.any((n) => b.genderOf(n) != 'unspecified');
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: b.isCancelled ? colors.surfaceContainerHighest : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Text(b.passengerName,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700))),
              StatusPill(bookingStatusLabel(b.status), good: b.isConfirmed),
            ]),
            const SizedBox(height: 4),
            Text('Seats ${b.seats.join(', ')} · ${b.phone}'),
            if (b.boardingSummary != null)
              Text(b.boardingSummary!,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            if (b.dropOffPoint != null) Text('Drop-off: ${b.dropOffPoint}'),
            if (b.notes != null)
              Text('Staff notes: ${b.notes}',
                  style: const TextStyle(color: AnrColors.muted)),
            if (b.hasCancelledSeats)
              Text('Cancelled seats ${b.cancelledSeats.join(', ')} '
                  '(released)', style: const TextStyle(
                      fontWeight: FontWeight.w600)),
            if (anyGender)
              Text(b.seatGenderSummary, style: const TextStyle(
                  color: AnrColors.muted)),
            Text('Reference ${b.shortRef} · Booked '
                '${formatTimestamp(b.createdAt)}'),
            const SizedBox(height: 6),
            if (b.isConfirmed)
              Text('Total ${formatMoney(b.totalMinor)}'
                  '${b.originalTotalMinor == null ? '' : ' (was '
                      '${formatMoney(b.originalTotalMinor!)})'} · Received '
                  '${formatMoney(b.paidMinor)} · Balance '
                  '${formatMoney(b.balanceMinor)} · '
                  '${paymentStatusLabel(b.paidMinor, b.totalMinor)}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            // Money due back on cancelled seats (booking still confirmed).
            if (b.isConfirmed && b.refundDueMinor > 0)
              Text(b.refundSummary, style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: b.refundPending ? colors.error : null)),
            if (b.isCancelled) ...[
              Text('Cancelled ${formatTimestamp(b.cancelledAt)} · Reason: '
                  '${b.cancellationReason ?? 'not recorded'}'),
              Text('Received before cancelling: ${formatMoney(b.paidMinor)}'),
              Text(b.refundSummary, style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: b.refundPending ? colors.error : null)),
            ],
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.tonalIcon(
                onPressed: locked ? null : () => openPayments(b),
                icon: const Icon(Icons.payments_outlined),
                label: Text(b.refundPending
                    ? 'Payments & record refund'
                    : 'Payments & refund'),
              ),
              if (b.isConfirmed && canCreate(context))
                OutlinedButton.icon(
                  onPressed: locked ? null : () => editBooking(b),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit details'),
                ),
              if (b.isConfirmed && canCreate(context))
                OutlinedButton.icon(
                  onPressed: locked ? null : () => changeSeats(b),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Change seats'),
                ),
              if (b.isConfirmed && b.seats.length > 1)
                OutlinedButton.icon(
                  onPressed: locked || cancelBlocked != null
                      ? null : () => cancelSeats(b),
                  icon: const Icon(Icons.event_busy_outlined),
                  label: const Text('Cancel seats…'),
                ),
              if (b.isConfirmed)
                OutlinedButton.icon(
                  onPressed: locked || cancelBlocked != null
                      ? null : () => cancelBooking(b),
                  icon: const Icon(Icons.cancel_outlined),
                  label: const Text('Cancel booking'),
                ),
            ]),
            if (b.isConfirmed && cancelBlocked != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(cancelBlocked,
                    style: Theme.of(context).textTheme.bodySmall),
              ),
          ],
        ),
      ),
    );
  }

  Booking? _bookingForSeat(int number) {
    for (final b in bookings) {
      if (b.isConfirmed && b.seats.contains(number)) return b;
    }
    return null;
  }

  void _inspectBookedSeat(int number) {
    final b = _bookingForSeat(number);
    if (b == null) return;
    final label = number.toString().padLeft(2, '0');
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Seat $label · ${b.passengerName} (${b.phone}) · '
            '${b.boardingSummary ?? 'Ref ${b.shortRef}'}',
          ),
        ),
      );
  }

  Widget seat(int number, bool locked, {bool isAisle = false}) {
    if (number == 0) {
      return SizedBox(
        height: 66,
        child: isAisle
            ? Center(
                child: Container(
                  width: 2,
                  height: 16,
                  decoration: BoxDecoration(
                    color: const Color(0xFFC9D7E6),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              )
            : null,
      );
    }
    final booked = reserved.contains(number);
    final chosen = selected.contains(number);
    final label = number.toString().padLeft(2, '0');
    final state = booked ? 'booked' : chosen ? 'selected' : 'available';
    final gender = booked ? reservedGender[number] ?? 'unspecified'
        : 'unspecified';
    final marker = seatGenderMarker(gender);
    final canTapFree = !(locked || booked || !canCreate(context));
    final holder = booked ? _bookingForSeat(number) : null;
    final tip = holder == null
        ? 'Seat $label · $state'
        : 'Seat $label · ${holder.passengerName} · ${holder.boardingSummary ?? holder.phone}';

    return Semantics(
      label: 'Seat $label, $state'
          '${marker == null ? '' : ', ${seatGenderLabel(gender).toLowerCase()} passenger'}',
      button: true,
      selected: chosen,
      excludeSemantics: true,
      onTap: canTapFree ? () => toggle(number) : null,
      child: Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 220),
        child: _CoachSeat(
          label: label,
          booked: booked,
          chosen: chosen,
          disabled: locked || (!booked && !canCreate(context)),
          genderMarker: marker,
          onTap: canTapFree
              ? () => toggle(number)
              : (booked ? () => _inspectBookedSeat(number) : null),
        ),
      ),
    );
  }

  void toggle(int number) => setState(() {
        if (!selected.add(number)) {
          selected.remove(number);
          genders.forget(number);
        }
      });
}

/// Top-down luxury coach seat with ergonomic headrest pillow, contoured
/// cushion, armrests, hover lift, and clear available/selected/booked states.
class _CoachSeat extends StatefulWidget {
  const _CoachSeat({
    required this.label,
    required this.booked,
    required this.chosen,
    required this.disabled,
    required this.genderMarker,
    required this.onTap,
  });

  final String label;
  final bool booked;
  final bool chosen;
  final bool disabled;
  final String? genderMarker;
  final VoidCallback? onTap;

  @override
  State<_CoachSeat> createState() => _CoachSeatState();
}

class _CoachSeatState extends State<_CoachSeat> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final booked = widget.booked;
    final chosen = widget.chosen;

    final List<Color> cushionColors = booked
        ? const [Color(0xFFDEE5EE), Color(0xFFD0D9E4)]
        : chosen
            ? const [AnrColors.ocean, AnrColors.blue]
            : hovered
                ? const [Color(0xFFF3F9FF), Color(0xFFE1F0FC)]
                : const [Colors.white, Color(0xFFF4F8FC)];

    final Color borderColor = booked
        ? const Color(0xFFB8C4D4)
        : chosen
            ? AnrColors.ink
            : hovered
                ? AnrColors.blue
                : const Color(0xFFB5C7DA);

    final Color headrestColor = booked
        ? const Color(0xFFBFCAD8)
        : chosen
            ? AnrColors.tileSky
            : hovered
                ? const Color(0xFFCDE5F8)
                : const Color(0xFFDFEAF4);

    final Color armColor = booked
        ? const Color(0xFFC5CFD9)
        : chosen
            ? AnrColors.navyLight
            : const Color(0xFFCEDAE7);

    final Color numColor = booked
        ? AnrColors.muted
        : chosen
            ? Colors.white
            : AnrColors.ink;

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          height: 66,
          transform: Matrix4.translationValues(0, hovered && !booked ? -2 : 0, 0),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Left & right armrests
              Positioned(
                left: 0,
                top: 22,
                bottom: 8,
                width: 4.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: armColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              Positioned(
                right: 0,
                top: 22,
                bottom: 8,
                width: 4.5,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: armColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              // Main contoured seat cushion
              Positioned.fill(
                left: 2.5,
                right: 2.5,
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: cushionColors,
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(13),
                      bottom: Radius.circular(10),
                    ),
                    border: Border.all(
                      color: borderColor,
                      width: chosen ? 2 : 1.3,
                    ),
                    boxShadow: booked
                        ? null
                        : [
                            BoxShadow(
                              color: chosen
                                  ? const Color(0x3D173F5F)
                                  : const Color(0x16173F5F),
                              blurRadius: chosen ? 10 : 6,
                              offset: const Offset(0, 3),
                            ),
                          ],
                  ),
                  child: Column(
                    children: [
                      // Headrest cushion pillow
                      Container(
                        height: 11,
                        margin: const EdgeInsets.fromLTRB(6, 4, 6, 0),
                        decoration: BoxDecoration(
                          color: headrestColor,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (booked)
                                const Icon(Icons.lock_outline,
                                    size: 13, color: AnrColors.muted)
                              else if (chosen)
                                const Icon(Icons.check_circle_rounded,
                                    size: 14, color: AnrColors.tileMint),
                              Text(
                                widget.label,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 1.15,
                                  fontWeight: FontWeight.w800,
                                  color: numColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Gender badge for booked seats (M / F)
              if (widget.genderMarker != null)
                Positioned(
                  top: -3,
                  right: 0,
                  child: GenderMarker(widget.genderMarker!),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "M" or "F" on a booked seat (passenger gender, staff information only).
class GenderMarker extends StatelessWidget {
  const GenderMarker(this.letter, {super.key});
  final String letter;

  @override
  Widget build(BuildContext context) {
    final isFemale = letter == 'F';
    return Container(
      width: 19,
      height: 19,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isFemale ? const Color(0xFF9C2E63) : AnrColors.ocean,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white, width: 1.3),
        boxShadow: const [
          BoxShadow(
            color: Color(0x28000000),
            blurRadius: 3,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        letter,
        textScaler: TextScaler.noScaling,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}

/// The driver's cockpit at the front of the coach.
class DriverMarker extends StatelessWidget {
  const DriverMarker({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Driver',
        child: ExcludeSemantics(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0xFFC6D5E4)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'DRIVER',
                  style: TextStyle(
                    color: AnrColors.ocean,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
                SizedBox(width: 6),
                SizedBox.square(
                  dimension: 22,
                  child: CustomPaint(painter: _SteeringWheelPainter()),
                ),
              ],
            ),
          ),
        ),
      );
}

class _SteeringWheelPainter extends CustomPainter {
  const _SteeringWheelPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2 - 2;
    final pen = Paint()
      ..color = AnrColors.ocean
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    canvas.drawCircle(c, r, pen);
    for (final angle in [math.pi / 2, math.pi * 7 / 6, -math.pi / 6]) {
      canvas.drawLine(
          c, c + Offset(math.cos(angle), math.sin(angle)) * r, pen);
    }
    canvas.drawCircle(c, r * 0.3, pen..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(_SteeringWheelPainter old) => false;
}

/// Legend for the luxury coach seat map.
class SeatLegend extends StatelessWidget {
  const SeatLegend({super.key});

  @override
  Widget build(BuildContext context) {
    Widget swatch(String label,
        {bool booked = false, bool chosen = false}) =>
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Container(
                width: 26,
                height: 28,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: booked
                        ? const [Color(0xFFDEE5EE), Color(0xFFD0D9E4)]
                        : chosen
                            ? const [AnrColors.ocean, AnrColors.blue]
                            : const [Colors.white, Color(0xFFF4F8FC)],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: booked
                        ? const Color(0xFFB8C4D4)
                        : chosen
                            ? AnrColors.ink
                            : const Color(0xFFB5C7DA),
                    width: chosen ? 1.8 : 1.2,
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      height: 5,
                      margin: const EdgeInsets.fromLTRB(4, 2.5, 4, 0),
                      decoration: BoxDecoration(
                        color: booked
                            ? const Color(0xFFBFCAD8)
                            : chosen
                                ? AnrColors.tileSky
                                : const Color(0xFFDFEAF4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Icon(
                          booked
                              ? Icons.lock_outline
                              : chosen
                                  ? Icons.check_circle_rounded
                                  : Icons.event_seat_outlined,
                          size: 12,
                          color: booked
                              ? AnrColors.muted
                              : chosen
                                  ? AnrColors.tileMint
                                  : AnrColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 13)),
          ],
        );

    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        swatch('Available'),
        swatch('Selected', chosen: true),
        swatch('Booked', booked: true),
        const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: GenderMarker('M')),
            SizedBox(width: 3),
            ExcludeSemantics(child: GenderMarker('F')),
            SizedBox(width: 6),
            Text(
              'Male / female passenger',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ],
        ),
      ],
    );
  }
}

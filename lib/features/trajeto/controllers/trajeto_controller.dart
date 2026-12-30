import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/location/location_service.dart';
import '../../../core/location/sharing_coordinator.dart';
import '../../radar/models/radar_group.dart';
import '../models/commute_models.dart';
import '../services/trajeto_native.dart';
import '../services/trajeto_service.dart';

/// Estado da tela Trajeto automático.
class TrajetoController extends ChangeNotifier {
  TrajetoController(
    this._service,
    this._coordinator,
    this._location,
    this._native,
    this._loadGroups,
  );

  final TrajetoService _service;
  final SharingCoordinator _coordinator;
  final LocationService _location;
  final TrajetoNative _native;
  final Future<List<RadarGroup>> Function() _loadGroups;

  CommuteDraft draft = CommuteDraft();
  CommuteState state = CommuteState.empty;
  List<RadarGroup> groups = const [];
  bool loading = true;
  bool saving = false;
  bool notifyTrips = false;
  String? error;
  LocationAccess? locationAccess;
  String manufacturer = '';

  bool get otherDevice =>
      state.deviceId != null &&
      state.deviceId != _coordinatorDeviceId &&
      state.enabled;

  String _coordinatorDeviceId = '';

  Future<void> load() async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      _coordinatorDeviceId = await _coordinator.deviceId();
      manufacturer = await _native.manufacturer();
      groups = await _loadGroups();
      state = await _service.getState();
      notifyTrips = await _service.notifyTrips();
      draft = state.configured
          ? CommuteDraft.fromState(state)
          : CommuteDraft(
              groups: [
                for (final g in groups)
                  CommuteGroupChoice(
                    groupId: g.id,
                    precision: g.kind == GroupKind.family ? 'exact' : 'approx',
                    name: g.name,
                    kind: g.kind,
                  ),
              ],
            );
      if (draft.groups.isEmpty && groups.isNotEmpty) {
        draft.groups = [
          for (final g in groups)
            CommuteGroupChoice(
              groupId: g.id,
              precision: g.kind == GroupKind.family ? 'exact' : 'approx',
              name: g.name,
              kind: g.kind,
            ),
        ];
      }
      locationAccess = await _location.ensureAccess();
    } on Object catch (e) {
      error = trajetoErrorMessage(e);
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void setHome(SavedPlace place) {
    draft.home = place;
    notifyListeners();
  }

  void setWork(SavedPlace place) {
    draft.work = place;
    notifyListeners();
  }

  void toggleGroup(RadarGroup group, bool selected) {
    final next = [...draft.groups];
    next.removeWhere((g) => g.groupId == group.id);
    if (selected) {
      next.add(
        CommuteGroupChoice(
          groupId: group.id,
          precision: group.kind == GroupKind.family ? 'exact' : 'approx',
          name: group.name,
          kind: group.kind,
        ),
      );
    }
    draft.groups = next;
    notifyListeners();
  }

  void setPrecision(String groupId, bool exact) {
    draft.groups = [
      for (final g in draft.groups)
        if (g.groupId == groupId)
          g.copyWith(precision: exact ? 'exact' : 'approx')
        else
          g,
    ];
    notifyListeners();
  }

  void toggleWeekday(int day) {
    final next = [...draft.weekdays];
    if (next.contains(day)) {
      next.remove(day);
    } else {
      next.add(day);
      next.sort();
    }
    draft.weekdays = next;
    notifyListeners();
  }

  void setUseWindows(bool value) {
    draft.useWindows = value;
    notifyListeners();
  }

  void setDuration(int minutes) {
    draft.maxDurationMinutes = minutes.clamp(
      CommuteState.minDurationMinutes,
      CommuteState.maxDurationMinutesBound,
    );
    notifyListeners();
  }

  void setTime({
    required bool outbound,
    required bool start,
    required String hhmmss,
  }) {
    if (outbound) {
      if (start) {
        draft.outboundStart = hhmmss;
      } else {
        draft.outboundEnd = hhmmss;
      }
    } else {
      if (start) {
        draft.inboundStart = hhmmss;
      } else {
        draft.inboundEnd = hhmmss;
      }
    }
    notifyListeners();
  }

  bool groupSelected(String groupId) =>
      draft.groups.any((g) => g.groupId == groupId);

  bool groupExact(String groupId) =>
      draft.groups.where((g) => g.groupId == groupId).firstOrNull?.exact ??
      true;

  Future<bool> ensureBackgroundPermission() async {
    final access = await _location.ensureBackgroundAccess();
    locationAccess = access;
    notifyListeners();
    if (access == LocationAccess.granted) return true;
    final outcome = await _native.requestBackgroundLocation();
    if (outcome == 'always' || outcome == 'granted') return true;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final status = await Permission.locationAlways.request();
      return status.isGranted;
    }
    return false;
  }

  Future<void> save({required bool enabled}) async {
    final validation = draft.validate();
    if (validation != null) throw TrajetoException(validation);
    saving = true;
    notifyListeners();
    try {
      draft.enabled = enabled;
      state = await _service.saveRule(
        draft: draft,
        deviceId: await _coordinator.deviceId(),
        devicePlatform: _coordinator.devicePlatform,
      );
      draft = CommuteDraft.fromState(state);
      await _coordinator.applyCommute(state);
    } on Object catch (e) {
      throw TrajetoException(trajetoErrorMessage(e));
    } finally {
      saving = false;
      notifyListeners();
    }
  }

  Future<void> pauseToday() async {
    final now = DateTime.now();
    final end = DateTime(now.year, now.month, now.day, 23, 59, 59);
    state = await _service.pauseUntil(end);
    draft = CommuteDraft.fromState(state);
    await _coordinator.applyCommute(state);
    notifyListeners();
  }

  Future<void> clearPause() async {
    state = await _service.pauseUntil(null);
    draft = CommuteDraft.fromState(state);
    await _coordinator.applyCommute(state);
    notifyListeners();
  }

  Future<void> stopTrip() async {
    await _service.end(sessionId: state.session?.id);
    await _native.stopTrip();
    await load();
    await _coordinator.sync();
  }

  Future<void> setNotifyTrips(bool value) async {
    notifyTrips = value;
    notifyListeners();
    await _service.setNotifyTrips(value);
  }

  Future<void> openSettings() => _location.openPermissionSettings();
}

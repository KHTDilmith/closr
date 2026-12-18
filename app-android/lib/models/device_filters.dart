import '../src/rust/api/app_api.dart';

/// Device categories a peer can advertise. Anything else is `unknown`.
const List<String> kKnownDeviceTypes = ['phone', 'tablet', 'laptop', 'desktop'];

/// Primary filter: which kind of device.
enum DeviceTypeFilter { all, phone, laptop, desktop, tablet }

/// Secondary filter / status tab.
enum DeviceStatusFilter {
  nearby,    // Available / Nearby devices (reachable right now)
  paired,    // Paired devices (both nearby and offline)
  notPaired, // Not Paired devices (nearby devices waiting to pair)
}

/// The device category of a peer, taken ONLY from what the device advertised.
/// The display name is never inspected: a phone called "Work PC" is still a phone,
/// and a device that does not advertise a type is `unknown` (shown under All only).
String peerCategory(DiscoveredPeerCard peer) {
  final t = peer.deviceType.trim().toLowerCase();
  return kKnownDeviceTypes.contains(t) ? t : 'unknown';
}

bool _matchesType(DiscoveredPeerCard p, DeviceTypeFilter f) {
  switch (f) {
    case DeviceTypeFilter.all:
      return true;
    case DeviceTypeFilter.phone:
      return peerCategory(p) == 'phone';
    case DeviceTypeFilter.laptop:
      return peerCategory(p) == 'laptop';
    case DeviceTypeFilter.desktop:
      return peerCategory(p) == 'desktop';
    case DeviceTypeFilter.tablet:
      return peerCategory(p) == 'tablet';
  }
}

bool _matchesStatus(DiscoveredPeerCard p, DeviceStatusFilter f) {
  final isOnline = p.addresses.isNotEmpty || p.endpoints.isNotEmpty;
  if (!isOnline) return false;
  switch (f) {
    case DeviceStatusFilter.nearby:
      return true;
    case DeviceStatusFilter.paired:
      return p.isTrusted;
    case DeviceStatusFilter.notPaired:
      return !p.isTrusted;
  }
}

/// Applies type + status filters and the optional text query.
List<DiscoveredPeerCard> applyDeviceFilters(
  List<DiscoveredPeerCard> peers, {
  DeviceTypeFilter type = DeviceTypeFilter.all,
  DeviceStatusFilter status = DeviceStatusFilter.nearby,
  String query = '',
}) {
  final q = query.trim().toLowerCase();
  return peers.where((p) {
    if (!_matchesType(p, type) || !_matchesStatus(p, status)) return false;
    if (q.isEmpty) return true;
    return p.deviceName.toLowerCase().contains(q) ||
        p.fingerprint.toLowerCase().contains(q) ||
        p.endpoints.any((e) => e.toLowerCase().contains(q)) ||
        p.addresses.any((a) => a.toLowerCase().contains(q)) ||
        peerCategory(p).contains(q);
  }).toList();
}

/// Count of devices matching a type filter for the currently active status filter.
int countForType(
  List<DiscoveredPeerCard> peers,
  DeviceTypeFilter type, {
  DeviceStatusFilter status = DeviceStatusFilter.nearby,
}) =>
    peers.where((p) => _matchesStatus(p, status) && _matchesType(p, type)).length;

/// Count of devices matching a status filter within the selected type.
int countForStatus(
  List<DiscoveredPeerCard> peers,
  DeviceStatusFilter status, {
  DeviceTypeFilter type = DeviceTypeFilter.all,
}) =>
    peers.where((p) => _matchesType(p, type) && _matchesStatus(p, status)).length;

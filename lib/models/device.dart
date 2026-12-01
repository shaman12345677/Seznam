class Device {
  Device({
    required this.id,
    required this.name,
    required this.type,
    this.ip,
    this.mac,
    this.building,
    this.door,
    this.floor,
    this.site,
    this.note,
  });

  final String id;
  final String name;

  /// pc | notebook | router | switch | printer | wifi | phone | camera | doorbell | server | other
  final String type;
  final String? ip;
  final String? mac;
  final String? building;
  final String? door;
  final String? floor;
  final String? site;
  final String? note;

  Device copyWith({
    String? id,
    String? name,
    String? type,
    String? ip,
    String? mac,
    String? building,
    String? door,
    String? floor,
    String? site,
    String? note,
  }) {
    return Device(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      ip: ip ?? this.ip,
      mac: mac ?? this.mac,
      building: building ?? this.building,
      door: door ?? this.door,
      floor: floor ?? this.floor,
      site: site ?? this.site,
      note: note ?? this.note,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'type': type,
        'ip': ip,
        'mac': mac,
        'building': building,
        'door': door,
        'floor': floor,
        'site': site,
        'note': note,
      };

  factory Device.fromMap(Map<String, Object?> map) => Device(
        id: map['id'] as String,
        name: map['name'] as String,
        type: map['type'] as String? ?? 'other',
        ip: map['ip'] as String?,
        mac: map['mac'] as String?,
        building: map['building'] as String?,
        door: map['door'] as String?,
        floor: map['floor'] as String?,
        site: map['site'] as String?,
        note: map['note'] as String?,
      );

  static const typeLabels = <String, String>{
    'pc': 'PC',
    'notebook': 'Notebook',
    'router': 'Router',
    'switch': 'Switch',
    'printer': 'Tiskárna',
    'wifi': 'Wi‑Fi',
    'phone': 'Telefon',
    'camera': 'Kamera',
    'doorbell': 'Zvonek',
    'server': 'Server',
    'other': 'Ostatní',
  };
}

class License {
  License({
    required this.id,
    required this.deviceId,
    required this.type,
    required this.key,
  });

  final String id;
  final String deviceId;
  final String type;
  final String key;

  License copyWith({
    String? id,
    String? deviceId,
    String? type,
    String? key,
  }) {
    return License(
      id: id ?? this.id,
      deviceId: deviceId ?? this.deviceId,
      type: type ?? this.type,
      key: key ?? this.key,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'device_id': deviceId,
        'type': type,
        'key': key,
      };

  factory License.fromMap(Map<String, Object?> map) => License(
        id: map['id'] as String,
        deviceId: map['device_id'] as String,
        type: map['type'] as String,
        key: map['key'] as String,
      );
}

class Location {
  Location({
    required this.id,
    required this.door,
    this.room,
    this.building,
    this.inventoryNote,
    this.site,
  });

  final String id;
  final String door;
  final String? room;
  final String? building;
  final String? inventoryNote;
  final String? site;

  Location copyWith({
    String? id,
    String? door,
    String? room,
    String? building,
    String? inventoryNote,
    String? site,
  }) {
    return Location(
      id: id ?? this.id,
      door: door ?? this.door,
      room: room ?? this.room,
      building: building ?? this.building,
      inventoryNote: inventoryNote ?? this.inventoryNote,
      site: site ?? this.site,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'door': door,
        'room': room,
        'building': building,
        'inventory_note': inventoryNote,
        'site': site,
      };

  factory Location.fromMap(Map<String, Object?> map) => Location(
        id: map['id'] as String,
        door: map['door'] as String,
        room: map['room'] as String?,
        building: map['building'] as String?,
        inventoryNote: map['inventory_note'] as String?,
        site: map['site'] as String?,
      );
}

class PersonDevice {
  PersonDevice({
    required this.personId,
    required this.deviceId,
  });

  final String personId;
  final String deviceId;

  Map<String, Object?> toMap() => {
        'person_id': personId,
        'device_id': deviceId,
      };
}

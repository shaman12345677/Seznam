class Person {
  Person({
    required this.id,
    required this.name,
    this.phone,
    this.email,
    this.login,
    this.department,
    this.workplace,
    this.role,
    this.note,
    this.active = true,
  });

  final String id;
  final String name;
  final String? phone;
  final String? email;
  final String? login;
  final String? department;
  final String? workplace;
  final String? role;
  final String? note;
  final bool active;

  Person copyWith({
    String? id,
    String? name,
    String? phone,
    String? email,
    String? login,
    String? department,
    String? workplace,
    String? role,
    String? note,
    bool? active,
  }) {
    return Person(
      id: id ?? this.id,
      name: name ?? this.name,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      login: login ?? this.login,
      department: department ?? this.department,
      workplace: workplace ?? this.workplace,
      role: role ?? this.role,
      note: note ?? this.note,
      active: active ?? this.active,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'phone': phone,
        'email': email,
        'login': login,
        'department': department,
        'workplace': workplace,
        'role': role,
        'note': note,
        'active': active ? 1 : 0,
      };

  factory Person.fromMap(Map<String, Object?> map) => Person(
        id: map['id'] as String,
        name: map['name'] as String,
        phone: map['phone'] as String?,
        email: map['email'] as String?,
        login: map['login'] as String?,
        department: map['department'] as String?,
        workplace: map['workplace'] as String?,
        role: map['role'] as String?,
        note: map['note'] as String?,
        active: (map['active'] as int? ?? 1) == 1,
      );
}

class AccessCode {
  AccessCode({
    required this.id,
    required this.personId,
    required this.type,
    required this.value,
  });

  final String id;
  final String personId;

  /// chip | pin | card
  final String type;
  final String value;

  String get typeLabel {
    switch (type) {
      case 'pin':
        return 'PIN';
      case 'chip':
        return 'Čip';
      case 'card':
        return 'Karta';
      default:
        return type;
    }
  }

  /// PIN and card codes should be masked in UI.
  bool get isSensitive => type == 'pin' || type == 'card';

  Map<String, Object?> toMap() => {
        'id': id,
        'person_id': personId,
        'type': type,
        'value': value,
      };

  AccessCode copyWith({
    String? id,
    String? personId,
    String? type,
    String? value,
  }) {
    return AccessCode(
      id: id ?? this.id,
      personId: personId ?? this.personId,
      type: type ?? this.type,
      value: value ?? this.value,
    );
  }

  factory AccessCode.fromMap(Map<String, Object?> map) => AccessCode(
        id: map['id'] as String,
        personId: map['person_id'] as String,
        type: map['type'] as String,
        value: map['value'] as String,
      );
}

class Credential {
  Credential({
    required this.id,
    this.personId,
    this.deviceId,
    required this.label,
    this.username,
    required this.secret,
  });

  final String id;
  final String? personId;
  final String? deviceId;
  final String label;
  final String? username;
  final String secret;

  Credential copyWith({
    String? id,
    String? personId,
    String? deviceId,
    String? label,
    String? username,
    String? secret,
  }) {
    return Credential(
      id: id ?? this.id,
      personId: personId ?? this.personId,
      deviceId: deviceId ?? this.deviceId,
      label: label ?? this.label,
      username: username ?? this.username,
      secret: secret ?? this.secret,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'person_id': personId,
        'device_id': deviceId,
        'label': label,
        'username': username,
        'secret': secret,
      };

  factory Credential.fromMap(Map<String, Object?> map) => Credential(
        id: map['id'] as String,
        personId: map['person_id'] as String?,
        deviceId: map['device_id'] as String?,
        label: map['label'] as String,
        username: map['username'] as String?,
        secret: map['secret'] as String,
      );
}

class CustomSection {
  CustomSection({
    required this.id,
    this.personId,
    this.deviceId,
    required this.title,
    this.sortOrder = 0,
  });

  final String id;
  final String? personId;
  final String? deviceId;
  final String title;
  final int sortOrder;

  CustomSection copyWith({
    String? id,
    String? personId,
    String? deviceId,
    String? title,
    int? sortOrder,
  }) {
    return CustomSection(
      id: id ?? this.id,
      personId: personId ?? this.personId,
      deviceId: deviceId ?? this.deviceId,
      title: title ?? this.title,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'person_id': personId,
        'device_id': deviceId,
        'title': title,
        'sort_order': sortOrder,
      };

  factory CustomSection.fromMap(Map<String, Object?> map) => CustomSection(
        id: map['id'] as String,
        personId: map['person_id'] as String?,
        deviceId: map['device_id'] as String?,
        title: map['title'] as String,
        sortOrder: (map['sort_order'] as int?) ?? 0,
      );
}

/// One suggested field inside a [SectionPresetSpec].
class SectionPresetField {
  const SectionPresetField(this.label, {this.isSecret = false});

  final String label;
  final bool isSecret;
}

/// Built-in section template (title + empty field labels).
class SectionPresetSpec {
  const SectionPresetSpec(this.title, this.fields);

  final String title;
  final List<SectionPresetField> fields;
}

/// Suggested section titles / field layouts when adding a custom section.
class SectionPresets {
  static const personSpecs = <SectionPresetSpec>[
    SectionPresetSpec('VPN', [
      SectionPresetField('Uživatel'),
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Server / profil'),
    ]),
    SectionPresetSpec('Office 365', [
      SectionPresetField('Účet'),
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('E-mail', [
      SectionPresetField('Adresa'),
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Server'),
    ]),
    SectionPresetSpec('Bakaláři', [
      SectionPresetField('Login'),
      SectionPresetField('Heslo', isSecret: true),
    ]),
    SectionPresetSpec('Docházka', [
      SectionPresetField('Login'),
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('Wi‑Fi', [
      SectionPresetField('SSID'),
      SectionPresetField('Heslo', isSecret: true),
    ]),
    SectionPresetSpec('Telefonní ústředna', [
      SectionPresetField('Číslo / linka'),
      SectionPresetField('PIN', isSecret: true),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('Poznámky', [
      SectionPresetField('Text'),
    ]),
  ];

  static const deviceSpecs = <SectionPresetSpec>[
    SectionPresetSpec('Hesla uživatelů', [
      SectionPresetField('Účet'),
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('BIOS / UEFI', [
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('Remote Desktop', [
      SectionPresetField('Hostitel'),
      SectionPresetField('Uživatel'),
      SectionPresetField('Heslo', isSecret: true),
    ]),
    SectionPresetSpec('Záloha', [
      SectionPresetField('Cíl / nástroj'),
      SectionPresetField('Účet'),
      SectionPresetField('Heslo', isSecret: true),
      SectionPresetField('Rozvrh'),
    ]),
    SectionPresetSpec('Licence SW', [
      SectionPresetField('Produkt'),
      SectionPresetField('Klíč', isSecret: true),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('Síť', [
      SectionPresetField('IP'),
      SectionPresetField('MAC'),
      SectionPresetField('Brána / DNS'),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('Hardware', [
      SectionPresetField('Výrobce / model'),
      SectionPresetField('Sériové číslo'),
      SectionPresetField('Poznámka'),
    ]),
    SectionPresetSpec('Poznámky', [
      SectionPresetField('Text'),
    ]),
  ];

  static List<String> get forPerson =>
      personSpecs.map((s) => s.title).toList(growable: false);

  static List<String> get forDevice =>
      deviceSpecs.map((s) => s.title).toList(growable: false);

  static List<SectionPresetSpec> specs({required bool forDevice}) =>
      forDevice ? deviceSpecs : personSpecs;
}

class CustomField {
  CustomField({
    required this.id,
    required this.sectionId,
    required this.label,
    required this.value,
    this.isSecret = false,
  });

  final String id;
  final String sectionId;
  final String label;
  final String value;
  final bool isSecret;

  CustomField copyWith({
    String? id,
    String? sectionId,
    String? label,
    String? value,
    bool? isSecret,
  }) {
    return CustomField(
      id: id ?? this.id,
      sectionId: sectionId ?? this.sectionId,
      label: label ?? this.label,
      value: value ?? this.value,
      isSecret: isSecret ?? this.isSecret,
    );
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'section_id': sectionId,
        'label': label,
        'value': value,
        'is_secret': isSecret ? 1 : 0,
      };

  factory CustomField.fromMap(Map<String, Object?> map) => CustomField(
        id: map['id'] as String,
        sectionId: map['section_id'] as String,
        label: map['label'] as String,
        value: map['value'] as String,
        isSecret: (map['is_secret'] as int? ?? 0) == 1,
      );
}

class CustomSectionDetail {
  CustomSectionDetail({required this.section, required this.fields});

  final CustomSection section;
  final List<CustomField> fields;
}

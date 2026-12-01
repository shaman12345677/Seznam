import 'package:sqflite/sqflite.dart';
import 'package:sqflite/utils/utils.dart';
import 'package:uuid/uuid.dart';

import '../import/importers.dart';
import '../models/device.dart';
import '../models/person.dart';
import '../vault/vault_store.dart';

enum SearchScope { all, devices, people }

class SearchHit {
  SearchHit({
    required this.kind,
    required this.id,
    required this.title,
    this.subtitle,
  });

  final SearchScope kind;
  final String id;
  final String title;
  final String? subtitle;
}

class PersonDetail {
  PersonDetail({
    required this.person,
    required this.codes,
    required this.credentials,
    required this.devices,
    this.sections = const [],
  });

  final Person person;
  final List<AccessCode> codes;
  final List<Credential> credentials;
  final List<Device> devices;
  final List<CustomSectionDetail> sections;
}

class DeviceDetail {
  DeviceDetail({
    required this.device,
    required this.credentials,
    required this.licenses,
    required this.people,
    this.location,
    this.sections = const [],
  });

  final Device device;
  final List<Credential> credentials;
  final List<License> licenses;
  final List<Person> people;
  final Location? location;
  final List<CustomSectionDetail> sections;
}

class Repository {
  Repository(this.store);

  final VaultStore store;
  final _uuid = const Uuid();
  bool autoPersist = true;

  Future<void> _maybePersist() async {
    if (autoPersist) await store.persist();
  }

  Future<void> runBatch(Future<void> Function() body) async {
    autoPersist = false;
    try {
      await body();
      await store.persist();
    } finally {
      autoPersist = true;
    }
  }

  /// "Pc-9" / "pc 9" / "pc9" → same compact token
  static String compactKey(String input) =>
      input.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String _sqlCompact(String expr) =>
      "replace(replace(replace(replace(replace(replace(lower($expr), '-', ''), ' ', ''), '.', ''), ':', ''), '_', ''), '/', '')";

  Future<List<SearchHit>> search(
    String query,
    SearchScope scope, {
    bool hideInactivePeople = true,
    bool searchSecrets = false,
    bool onlyWithAccessCode = false,
    String? deviceSite,
  }) async {
    final q = query.trim().toLowerCase();
    final compact = compactKey(query);
    final like = '%$q%';
    final compactLike = compact.isEmpty ? null : '%$compact%';
    final hits = <SearchHit>[];
    final activeClause = hideInactivePeople ? 'AND p.active = 1' : '';
    final accessCodeClause = onlyWithAccessCode
        ? 'AND EXISTS (SELECT 1 FROM access_codes ac WHERE ac.person_id = p.id)'
        : '';
    final personSecretClause = searchSecrets
        ? 'OR lower(ifnull(c.secret,\'\')) LIKE ? OR lower(ifnull(cf.value,\'\')) LIKE ?'
        : '';
    final personArgCount = searchSecrets ? 15 : 13;
    final deviceSecretClause = searchSecrets
        ? 'OR lower(ifnull(c.secret,\'\')) LIKE ? OR lower(l.key) LIKE ? OR lower(ifnull(cf.value,\'\')) LIKE ?'
        : 'OR lower(l.key) LIKE ?';
    final deviceArgCount = searchSecrets ? 15 : 13;
    final siteFilter = deviceSite;
    final siteClause = siteFilter == null
        ? ''
        : siteFilter.isEmpty
            ? "AND ifnull(trim(d.site),'') = ''"
            : 'AND ifnull(d.site,\'\') = ?';
    final siteArgs = <Object?>[
      if (siteFilter != null && siteFilter.isNotEmpty) siteFilter,
    ];

    if (scope == SearchScope.all || scope == SearchScope.people) {
      final people = q.isEmpty
          ? await store.db.rawQuery('''
SELECT p.* FROM persons p
WHERE 1=1 $activeClause $accessCodeClause
ORDER BY p.name COLLATE NOCASE
''')
          : await store.db.rawQuery('''
SELECT DISTINCT p.* FROM persons p
LEFT JOIN access_codes a ON a.person_id = p.id
LEFT JOIN credentials c ON c.person_id = p.id
LEFT JOIN custom_sections cs ON cs.person_id = p.id
LEFT JOIN custom_fields cf ON cf.section_id = cs.id
WHERE (1=1 $activeClause $accessCodeClause) AND (
   lower(p.name) LIKE ? OR lower(ifnull(p.phone,'')) LIKE ?
   OR lower(ifnull(p.email,'')) LIKE ? OR lower(ifnull(p.login,'')) LIKE ?
   OR lower(ifnull(p.department,'')) LIKE ? OR lower(ifnull(p.workplace,'')) LIKE ?
   OR lower(ifnull(p.role,'')) LIKE ? OR lower(ifnull(p.note,'')) LIKE ?
   OR lower(a.value) LIKE ? OR lower(ifnull(c.username,'')) LIKE ?
   OR lower(c.label) LIKE ?
   OR lower(ifnull(cs.title,'')) LIKE ?
   OR lower(ifnull(cf.label,'')) LIKE ?
   $personSecretClause
   OR ${_sqlCompact('p.name')} LIKE ?
   OR ${_sqlCompact('ifnull(p.login,\'\')')} LIKE ?
   OR ${_sqlCompact('ifnull(p.phone,\'\')')} LIKE ?
   OR ${_sqlCompact('ifnull(a.value,\'\')')} LIKE ?
)
ORDER BY p.name COLLATE NOCASE
''', [
              ...List.filled(personArgCount, like),
              compactLike ?? like,
              compactLike ?? like,
              compactLike ?? like,
              compactLike ?? like,
            ]);

      for (final row in people) {
        final person = Person.fromMap(row);
        hits.add(SearchHit(
          kind: SearchScope.people,
          id: person.id,
          title: person.name,
          subtitle: [
            if (!person.active) 'Neaktivní',
            if (person.role != null && person.role!.isNotEmpty) person.role,
            if (person.email != null && person.email!.isNotEmpty) person.email,
            if (person.phone != null && person.phone!.isNotEmpty) person.phone,
          ].join(' · '),
        ));
      }
    }

    if (scope == SearchScope.all || scope == SearchScope.devices) {
      final devices = q.isEmpty
          ? await store.db.rawQuery('''
SELECT d.* FROM devices d
WHERE 1=1 $siteClause
ORDER BY d.name COLLATE NOCASE
''', siteArgs)
          : await store.db.rawQuery('''
SELECT DISTINCT d.* FROM devices d
LEFT JOIN credentials c ON c.device_id = d.id
LEFT JOIN licenses l ON l.device_id = d.id
LEFT JOIN custom_sections cs ON cs.device_id = d.id
LEFT JOIN custom_fields cf ON cf.section_id = cs.id
WHERE (1=1 $siteClause) AND (
   lower(d.name) LIKE ? OR lower(ifnull(d.ip,'')) LIKE ?
   OR lower(ifnull(d.mac,'')) LIKE ? OR lower(ifnull(d.door,'')) LIKE ?
   OR lower(ifnull(d.building,'')) LIKE ? OR lower(ifnull(d.site,'')) LIKE ?
   OR lower(ifnull(d.note,'')) LIKE ? OR lower(d.type) LIKE ?
   OR lower(ifnull(c.username,'')) LIKE ? OR lower(c.label) LIKE ?
   OR lower(ifnull(cs.title,'')) LIKE ?
   OR lower(ifnull(cf.label,'')) LIKE ?
   $deviceSecretClause
   OR ${_sqlCompact('d.name')} LIKE ?
   OR ${_sqlCompact('ifnull(d.ip,\'\')')} LIKE ?
   OR ${_sqlCompact('ifnull(d.mac,\'\')')} LIKE ?
   OR ${_sqlCompact('ifnull(d.door,\'\')')} LIKE ?
)
ORDER BY d.name COLLATE NOCASE
''', [
              ...siteArgs,
              ...List.filled(deviceArgCount, like),
              compactLike ?? like,
              compactLike ?? like,
              compactLike ?? like,
              compactLike ?? like,
            ]);

      for (final row in devices) {
        final device = Device.fromMap(row);
        hits.add(SearchHit(
          kind: SearchScope.devices,
          id: device.id,
          title: device.name,
          subtitle: [
            Device.typeLabels[device.type] ?? device.type,
            if (device.ip != null && device.ip!.isNotEmpty) device.ip,
            if (device.door != null && device.door!.isNotEmpty)
              'Dveře ${device.door}',
            if (device.site != null && device.site!.isNotEmpty) device.site,
          ].join(' · '),
        ));
      }
    }

    return hits;
  }

  /// Runs importers inside a transaction and rolls back — for preview only.
  Future<ImportResult> previewImport(List<String> paths) async {
    final wasAuto = autoPersist;
    autoPersist = false;
    await store.db.execute('BEGIN IMMEDIATE');
    try {
      final importers = Importers(this);
      var result = ImportResult();
      for (final path in paths) {
        result = result.merge(await importers.importFile(path));
      }
      return result;
    } finally {
      await store.db.execute('ROLLBACK');
      autoPersist = wasAuto;
    }
  }

  Future<PersonDetail> getPersonDetail(String id) async {
    final rows =
        await store.db.query('persons', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw StateError('Uživatel nenalezen');
    final person = Person.fromMap(rows.first);

    final codes = (await store.db.query(
      'access_codes',
      where: 'person_id = ?',
      whereArgs: [id],
    ))
        .map(AccessCode.fromMap)
        .toList();

    final credentials = (await store.db.query(
      'credentials',
      where: 'person_id = ?',
      whereArgs: [id],
    ))
        .map(Credential.fromMap)
        .toList();

    final deviceRows = await store.db.rawQuery('''
SELECT d.* FROM devices d
INNER JOIN person_devices pd ON pd.device_id = d.id
WHERE pd.person_id = ?
ORDER BY d.name COLLATE NOCASE
''', [id]);
    final devices = deviceRows.map(Device.fromMap).toList();
    final sections = await _sectionsFor(personId: id);

    return PersonDetail(
      person: person,
      codes: codes,
      credentials: credentials,
      devices: devices,
      sections: sections,
    );
  }

  Future<DeviceDetail> getDeviceDetail(String id) async {
    final rows =
        await store.db.query('devices', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw StateError('Zařízení nenalezeno');
    final device = Device.fromMap(rows.first);

    final credentials = (await store.db.query(
      'credentials',
      where: 'device_id = ?',
      whereArgs: [id],
    ))
        .map(Credential.fromMap)
        .toList();

    final licenses = (await store.db.query(
      'licenses',
      where: 'device_id = ?',
      whereArgs: [id],
    ))
        .map(License.fromMap)
        .toList();

    final peopleRows = await store.db.rawQuery('''
SELECT p.* FROM persons p
INNER JOIN person_devices pd ON pd.person_id = p.id
WHERE pd.device_id = ?
ORDER BY p.name COLLATE NOCASE
''', [id]);
    final people = peopleRows.map(Person.fromMap).toList();

    Location? location;
    if (device.door != null && device.door!.trim().isNotEmpty) {
      final doorKey = device.door!.replaceAll(RegExp(r'[^0-9]'), '');
      if (doorKey.isNotEmpty) {
        final locRows = await store.db.query(
          'locations',
          where: "door LIKE ? OR door = ?",
          whereArgs: ['%$doorKey%', doorKey],
          limit: 1,
        );
        if (locRows.isNotEmpty) {
          location = Location.fromMap(locRows.first);
        }
      }
    }

    final sections = await _sectionsFor(deviceId: id);

    return DeviceDetail(
      device: device,
      credentials: credentials,
      licenses: licenses,
      people: people,
      location: location,
      sections: sections,
    );
  }

  Future<List<CustomSectionDetail>> _sectionsFor({
    String? personId,
    String? deviceId,
  }) async {
    final rows = personId != null
        ? await store.db.query(
            'custom_sections',
            where: 'person_id = ?',
            whereArgs: [personId],
            orderBy: 'sort_order ASC, title COLLATE NOCASE',
          )
        : await store.db.query(
            'custom_sections',
            where: 'device_id = ?',
            whereArgs: [deviceId],
            orderBy: 'sort_order ASC, title COLLATE NOCASE',
          );
    final result = <CustomSectionDetail>[];
    for (final row in rows) {
      final section = CustomSection.fromMap(row);
      final fields = (await store.db.query(
        'custom_fields',
        where: 'section_id = ?',
        whereArgs: [section.id],
        orderBy: 'label COLLATE NOCASE',
      ))
          .map(CustomField.fromMap)
          .toList();
      result.add(CustomSectionDetail(section: section, fields: fields));
    }
    return result;
  }

  Future<int> _nextSectionSortOrder({
    String? personId,
    String? deviceId,
  }) async {
    final rows = personId != null
        ? await store.db.rawQuery(
            'SELECT MAX(sort_order) AS m FROM custom_sections WHERE person_id = ?',
            [personId],
          )
        : await store.db.rawQuery(
            'SELECT MAX(sort_order) AS m FROM custom_sections WHERE device_id = ?',
            [deviceId],
          );
    final max = rows.first['m'] as int?;
    return (max ?? -1) + 1;
  }

  /// Titles already used on any person/device of the same kind.
  Future<List<String>> knownSectionTitles({required bool forDevice}) async {
    final rows = await store.db.rawQuery(
      forDevice
          ? '''
SELECT DISTINCT title FROM custom_sections
WHERE device_id IS NOT NULL
ORDER BY title COLLATE NOCASE'''
          : '''
SELECT DISTINCT title FROM custom_sections
WHERE person_id IS NOT NULL
ORDER BY title COLLATE NOCASE''',
    );
    return rows
        .map((r) => (r['title'] as String?)?.trim() ?? '')
        .where((t) => t.isNotEmpty)
        .toList();
  }

  Future<CustomSection> addCustomSection(CustomSection section) async {
    final withOrder = section.sortOrder == 0
        ? section.copyWith(
            sortOrder: await _nextSectionSortOrder(
              personId: section.personId,
              deviceId: section.deviceId,
            ),
          )
        : section;
    await store.db.insert('custom_sections', withOrder.toMap());
    await _maybePersist();
    return withOrder;
  }

  Future<void> reorderCustomSections(List<String> orderedIds) async {
    final batch = store.db.batch();
    for (var i = 0; i < orderedIds.length; i++) {
      batch.update(
        'custom_sections',
        {'sort_order': i},
        where: 'id = ?',
        whereArgs: [orderedIds[i]],
      );
    }
    await batch.commit(noResult: true);
    await _maybePersist();
  }

  Future<void> updateCustomSection(CustomSection section) async {
    await store.db.update(
      'custom_sections',
      section.toMap(),
      where: 'id = ?',
      whereArgs: [section.id],
    );
    await _maybePersist();
  }

  Future<void> deleteCustomSection(String id) async {
    await store.db
        .delete('custom_fields', where: 'section_id = ?', whereArgs: [id]);
    await store.db.delete('custom_sections', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  Future<CustomField> addCustomField(CustomField field) async {
    await store.db.insert('custom_fields', field.toMap());
    await _maybePersist();
    return field;
  }

  Future<void> updateCustomField(CustomField field) async {
    await store.db.update(
      'custom_fields',
      field.toMap(),
      where: 'id = ?',
      whereArgs: [field.id],
    );
    await _maybePersist();
  }

  Future<void> deleteCustomField(String id) async {
    await store.db.delete('custom_fields', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  Future<Person> upsertPerson(Person person) async {
    await store.db.insert(
      'persons',
      person.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _maybePersist();
    return person;
  }

  Future<void> deletePerson(String id) async {
    final sections = await store.db.query(
      'custom_sections',
      where: 'person_id = ?',
      whereArgs: [id],
    );
    for (final s in sections) {
      await store.db.delete(
        'custom_fields',
        where: 'section_id = ?',
        whereArgs: [s['id']],
      );
    }
    await store.db
        .delete('custom_sections', where: 'person_id = ?', whereArgs: [id]);
    await store.db
        .delete('access_codes', where: 'person_id = ?', whereArgs: [id]);
    await store.db
        .delete('credentials', where: 'person_id = ?', whereArgs: [id]);
    await store.db
        .delete('person_devices', where: 'person_id = ?', whereArgs: [id]);
    await store.db.delete('persons', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  Future<Device> upsertDevice(Device device) async {
    await store.db.insert(
      'devices',
      device.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _maybePersist();
    return device;
  }

  Future<void> deleteDevice(String id) async {
    final sections = await store.db.query(
      'custom_sections',
      where: 'device_id = ?',
      whereArgs: [id],
    );
    for (final s in sections) {
      await store.db.delete(
        'custom_fields',
        where: 'section_id = ?',
        whereArgs: [s['id']],
      );
    }
    await store.db
        .delete('custom_sections', where: 'device_id = ?', whereArgs: [id]);
    await store.db
        .delete('credentials', where: 'device_id = ?', whereArgs: [id]);
    await store.db.delete('licenses', where: 'device_id = ?', whereArgs: [id]);
    await store.db
        .delete('person_devices', where: 'device_id = ?', whereArgs: [id]);
    await store.db.delete('devices', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  Future<AccessCode?> addAccessCode(AccessCode code) async {
    final existing = await store.db.query(
      'access_codes',
      where: 'person_id = ? AND value = ?',
      whereArgs: [code.personId, code.value],
      limit: 1,
    );
    if (existing.isNotEmpty) return null;
    await store.db.insert('access_codes', code.toMap());
    await _maybePersist();
    return code;
  }

  Future<void> updateAccessCode(AccessCode code) async {
    await store.db.update(
      'access_codes',
      code.toMap(),
      where: 'id = ?',
      whereArgs: [code.id],
    );
    await _maybePersist();
  }

  Future<void> deleteAccessCode(String id) async {
    await store.db.delete('access_codes', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  /// Creates a section from a built-in preset (empty field values).
  Future<CustomSection> addSectionFromPreset({
    required SectionPresetSpec preset,
    String? toPersonId,
    String? toDeviceId,
  }) async {
    final section = await addCustomSection(CustomSection(
      id: _uuid.v4(),
      personId: toPersonId,
      deviceId: toDeviceId,
      title: preset.title,
    ));
    for (final field in preset.fields) {
      await addCustomField(CustomField(
        id: _uuid.v4(),
        sectionId: section.id,
        label: field.label,
        value: '',
        isSecret: field.isSecret,
      ));
    }
    return section;
  }

  /// Copies section title + empty fields (labels/secret flags) onto another entity.
  Future<CustomSection> copySectionTemplate({
    required String fromSectionId,
    String? toPersonId,
    String? toDeviceId,
  }) async {
    final rows = await store.db.query(
      'custom_sections',
      where: 'id = ?',
      whereArgs: [fromSectionId],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('Sekce nenalezena');
    final source = CustomSection.fromMap(rows.first);
    final fields = await store.db.query(
      'custom_fields',
      where: 'section_id = ?',
      whereArgs: [fromSectionId],
      orderBy: 'label COLLATE NOCASE',
    );
    final section = await addCustomSection(CustomSection(
      id: _uuid.v4(),
      personId: toPersonId,
      deviceId: toDeviceId,
      title: source.title,
    ));
    for (final row in fields) {
      final f = CustomField.fromMap(row);
      await addCustomField(CustomField(
        id: _uuid.v4(),
        sectionId: section.id,
        label: f.label,
        value: '',
        isSecret: f.isSecret,
      ));
    }
    return section;
  }

  Future<List<CustomSectionDetail>> listSectionTemplates({
    required bool forDevice,
  }) async {
    final rows = await store.db.rawQuery(
      forDevice
          ? '''
SELECT * FROM custom_sections
WHERE device_id IS NOT NULL
ORDER BY title COLLATE NOCASE, sort_order ASC'''
          : '''
SELECT * FROM custom_sections
WHERE person_id IS NOT NULL
ORDER BY title COLLATE NOCASE, sort_order ASC''',
    );
    // Prefer one sample per title.
    final seen = <String>{};
    final out = <CustomSectionDetail>[];
    for (final row in rows) {
      final section = CustomSection.fromMap(row);
      final key = section.title.toLowerCase();
      if (!seen.add(key)) continue;
      final fields = (await store.db.query(
        'custom_fields',
        where: 'section_id = ?',
        whereArgs: [section.id],
        orderBy: 'label COLLATE NOCASE',
      ))
          .map(CustomField.fromMap)
          .toList();
      out.add(CustomSectionDetail(section: section, fields: fields));
    }
    return out;
  }

  Future<Credential?> addCredential(Credential credential) async {
    final existing = await store.db.query(
      'credentials',
      where:
          'ifnull(person_id,\'\') = ? AND ifnull(device_id,\'\') = ? AND label = ? AND secret = ? AND ifnull(username,\'\') = ?',
      whereArgs: [
        credential.personId ?? '',
        credential.deviceId ?? '',
        credential.label,
        credential.secret,
        credential.username ?? '',
      ],
      limit: 1,
    );
    if (existing.isNotEmpty) return null;
    await store.db.insert('credentials', credential.toMap());
    await _maybePersist();
    return credential;
  }

  Future<void> updateCredential(Credential credential) async {
    await store.db.update(
      'credentials',
      credential.toMap(),
      where: 'id = ?',
      whereArgs: [credential.id],
    );
    await _maybePersist();
  }

  Future<void> deleteCredential(String id) async {
    await store.db.delete('credentials', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  Future<License?> addLicense(License license) async {
    final existing = await store.db.query(
      'licenses',
      where: 'device_id = ? AND type = ? AND key = ?',
      whereArgs: [license.deviceId, license.type, license.key],
      limit: 1,
    );
    if (existing.isNotEmpty) return null;
    await store.db.insert('licenses', license.toMap());
    await _maybePersist();
    return license;
  }

  Future<void> updateLicense(License license) async {
    await store.db.update(
      'licenses',
      license.toMap(),
      where: 'id = ?',
      whereArgs: [license.id],
    );
    await _maybePersist();
  }

  Future<void> deleteLicense(String id) async {
    await store.db.delete('licenses', where: 'id = ?', whereArgs: [id]);
    await _maybePersist();
  }

  Future<Location> upsertLocation(Location location) async {
    await store.db.insert(
      'locations',
      location.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _maybePersist();
    return location;
  }

  Future<void> linkPersonDevice(String personId, String deviceId) async {
    await store.db.insert(
      'person_devices',
      {'person_id': personId, 'device_id': deviceId},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    await _maybePersist();
  }

  Future<void> unlinkPersonDevice(String personId, String deviceId) async {
    await store.db.delete(
      'person_devices',
      where: 'person_id = ? AND device_id = ?',
      whereArgs: [personId, deviceId],
    );
    await _maybePersist();
  }

  /// Devices not yet linked to [personId], optionally filtered by [query].
  Future<List<Device>> devicesForLinking(String personId, {String query = ''}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      final rows = await store.db.rawQuery('''
SELECT d.* FROM devices d
WHERE d.id NOT IN (SELECT device_id FROM person_devices WHERE person_id = ?)
ORDER BY d.name COLLATE NOCASE
LIMIT 200
''', [personId]);
      return rows.map(Device.fromMap).toList();
    }
    final rows = await store.db.rawQuery('''
SELECT d.* FROM devices d
WHERE d.id NOT IN (SELECT device_id FROM person_devices WHERE person_id = ?)
  AND (lower(d.name) LIKE ? OR lower(ifnull(d.ip,'')) LIKE ?
       OR lower(ifnull(d.door,'')) LIKE ? OR lower(ifnull(d.mac,'')) LIKE ?)
ORDER BY d.name COLLATE NOCASE
LIMIT 200
''', [personId, '%$q%', '%$q%', '%$q%', '%$q%']);
    return rows.map(Device.fromMap).toList();
  }

  /// People not yet linked to [deviceId], optionally filtered by [query].
  Future<List<Person>> peopleForLinking(String deviceId, {String query = ''}) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) {
      final rows = await store.db.rawQuery('''
SELECT p.* FROM persons p
WHERE p.id NOT IN (SELECT person_id FROM person_devices WHERE device_id = ?)
ORDER BY p.name COLLATE NOCASE
LIMIT 200
''', [deviceId]);
      return rows.map(Person.fromMap).toList();
    }
    final rows = await store.db.rawQuery('''
SELECT p.* FROM persons p
WHERE p.id NOT IN (SELECT person_id FROM person_devices WHERE device_id = ?)
  AND (lower(p.name) LIKE ? OR lower(ifnull(p.role,'')) LIKE ?
       OR lower(ifnull(p.phone,'')) LIKE ?)
ORDER BY p.name COLLATE NOCASE
LIMIT 200
''', [deviceId, '%$q%', '%$q%', '%$q%']);
    return rows.map(Person.fromMap).toList();
  }

  Future<Person?> findPersonByName(String name) async {
    final rows = await store.db.query(
      'persons',
      where: 'lower(name) = lower(?)',
      whereArgs: [name.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Person.fromMap(rows.first);
  }

  Future<Device?> findDeviceByNameOrIp({String? name, String? ip}) async {
    if (name != null && name.trim().isNotEmpty) {
      final byName = await store.db.query(
        'devices',
        where: 'lower(name) = lower(?)',
        whereArgs: [name.trim()],
        limit: 1,
      );
      if (byName.isNotEmpty) return Device.fromMap(byName.first);
    }
    if (ip != null && ip.trim().isNotEmpty) {
      final byIp = await store.db.query(
        'devices',
        where: 'ip = ?',
        whereArgs: [ip.trim()],
        limit: 1,
      );
      if (byIp.isNotEmpty) return Device.fromMap(byIp.first);
    }
    return null;
  }

  String newId() => _uuid.v4();

  /// Distinct device sites for filter chips. Empty string = devices without site.
  Future<List<String>> listDeviceSites() async {
    final rows = await store.db.rawQuery('''
SELECT DISTINCT ifnull(trim(site), '') AS site
FROM devices
ORDER BY CASE WHEN ifnull(trim(site), '') = '' THEN 1 ELSE 0 END,
         site COLLATE NOCASE
''');
    return rows.map((r) => (r['site'] as String?) ?? '').toList();
  }

  Future<({int persons, int devices})> counts() async {
    final p = firstIntValue(
          await store.db.rawQuery('SELECT COUNT(*) FROM persons'),
        ) ??
        0;
    final d = firstIntValue(
          await store.db.rawQuery('SELECT COUNT(*) FROM devices'),
        ) ??
        0;
    return (persons: p, devices: d);
  }

  /// Removes duplicate access codes / credentials / licenses (keeps one of each).
  Future<({int codes, int credentials, int licenses})> cleanupDuplicates() async {
    var codes = 0;
    var credentials = 0;
    var licenses = 0;

    // Same person + same value (even if type differs: chip/pin/card)
    final dupCodes = await store.db.rawQuery('''
SELECT person_id, value, MIN(rowid) AS keep_rowid, COUNT(*) AS cnt
FROM access_codes
GROUP BY person_id, value
HAVING cnt > 1
''');
    for (final row in dupCodes) {
      final deleted = await store.db.rawDelete('''
DELETE FROM access_codes
WHERE person_id = ? AND value = ? AND rowid != ?
''', [
        row['person_id'],
        row['value'],
        row['keep_rowid'],
      ]);
      codes += deleted;
    }

    final dupCreds = await store.db.rawQuery('''
SELECT ifnull(person_id,'') AS person_id,
       ifnull(device_id,'') AS device_id,
       label, secret, ifnull(username,'') AS username,
       MIN(rowid) AS keep_rowid, COUNT(*) AS cnt
FROM credentials
GROUP BY ifnull(person_id,''), ifnull(device_id,''), label, secret, ifnull(username,'')
HAVING cnt > 1
''');
    for (final row in dupCreds) {
      final deleted = await store.db.rawDelete('''
DELETE FROM credentials
WHERE ifnull(person_id,'') = ? AND ifnull(device_id,'') = ?
  AND label = ? AND secret = ? AND ifnull(username,'') = ?
  AND rowid != ?
''', [
        row['person_id'],
        row['device_id'],
        row['label'],
        row['secret'],
        row['username'],
        row['keep_rowid'],
      ]);
      credentials += deleted;
    }

    final dupLicenses = await store.db.rawQuery('''
SELECT device_id, type, key, MIN(rowid) AS keep_rowid, COUNT(*) AS cnt
FROM licenses
GROUP BY device_id, type, key
HAVING cnt > 1
''');
    for (final row in dupLicenses) {
      final deleted = await store.db.rawDelete('''
DELETE FROM licenses
WHERE device_id = ? AND type = ? AND key = ? AND rowid != ?
''', [
        row['device_id'],
        row['type'],
        row['key'],
        row['keep_rowid'],
      ]);
      licenses += deleted;
    }

    await _maybePersist();
    return (codes: codes, credentials: credentials, licenses: licenses);
  }
}

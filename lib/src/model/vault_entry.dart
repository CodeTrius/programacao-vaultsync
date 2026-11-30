class VaultEntry {
  const VaultEntry({
    required this.id,
    required this.title,
    required this.username,
    required this.password,
    required this.url,
    required this.notes,
    required this.createdAt,
    required this.updatedAt,
    this.isFavorite = false,
  });

  final String id;
  final String title;
  final String username;
  final String password;
  final String url;
  final String notes;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isFavorite;

  VaultEntry copyWith({
    String? title,
    String? username,
    String? password,
    String? url,
    String? notes,
    DateTime? updatedAt,
    bool? isFavorite,
  }) {
    return VaultEntry(
      id: id,
      title: title ?? this.title,
      username: username ?? this.username,
      password: password ?? this.password,
      url: url ?? this.url,
      notes: notes ?? this.notes,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'username': username,
    'password': password,
    'url': url,
    'notes': notes,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'isFavorite': isFavorite,
  };

  factory VaultEntry.fromJson(Map<String, Object?> json) {
    return VaultEntry(
      id: json['id']! as String,
      title: json['title']! as String,
      username: json['username'] as String? ?? '',
      password: json['password']! as String,
      url: json['url'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      createdAt: DateTime.parse(json['createdAt']! as String),
      updatedAt: DateTime.parse(json['updatedAt']! as String),
      isFavorite: json['isFavorite'] as bool? ?? false,
    );
  }
}

class VaultDocument {
  const VaultDocument({
    required this.entries,
    required this.revision,
    required this.updatedAt,
    this.tombstones = const [],
  });

  factory VaultDocument.empty() => VaultDocument(
    entries: const [],
    revision: 0,
    updatedAt: DateTime.now().toUtc(),
    tombstones: const [],
  );

  final List<VaultEntry> entries;
  final List<VaultTombstone> tombstones;
  final int revision;
  final DateTime updatedAt;

  VaultDocument copyWith({
    required List<VaultEntry> entries,
    List<VaultTombstone>? tombstones,
  }) {
    return VaultDocument(
      entries: List.unmodifiable(entries),
      tombstones: List.unmodifiable(tombstones ?? this.tombstones),
      revision: revision + 1,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  Map<String, Object?> toJson() => {
    'schemaVersion': 2,
    'revision': revision,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'entries': entries.map((entry) => entry.toJson()).toList(),
    'tombstones': tombstones.map((item) => item.toJson()).toList(),
  };

  factory VaultDocument.fromJson(Map<String, Object?> json) {
    final schemaVersion = json['schemaVersion'];
    if (schemaVersion != 1 && schemaVersion != 2) {
      throw const FormatException('Versão de cofre não suportada.');
    }

    final rawEntries = json['entries'];
    if (rawEntries is! List<Object?>) {
      throw const FormatException('Lista de credenciais inválida.');
    }

    return VaultDocument(
      entries: List.unmodifiable(
        rawEntries.map(
          (item) => VaultEntry.fromJson(item! as Map<String, Object?>),
        ),
      ),
      revision: json['revision']! as int,
      updatedAt: DateTime.parse(json['updatedAt']! as String),
      tombstones: schemaVersion == 1
          ? const []
          : List.unmodifiable(
              (json['tombstones']! as List<Object?>).map(
                (item) =>
                    VaultTombstone.fromJson(item! as Map<String, Object?>),
              ),
            ),
    );
  }
}

class VaultTombstone {
  const VaultTombstone({required this.entryId, required this.deletedAt});

  final String entryId;
  final DateTime deletedAt;

  Map<String, Object?> toJson() => {
    'entryId': entryId,
    'deletedAt': deletedAt.toUtc().toIso8601String(),
  };

  factory VaultTombstone.fromJson(Map<String, Object?> json) {
    return VaultTombstone(
      entryId: json['entryId']! as String,
      deletedAt: DateTime.parse(json['deletedAt']! as String),
    );
  }
}

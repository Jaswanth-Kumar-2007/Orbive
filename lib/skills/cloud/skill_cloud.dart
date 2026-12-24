import 'dart:convert';

import 'package:dio/dio.dart';

/// One entry of the cloud catalog (`skills/index.json` in the Firebase Storage bucket).
class CloudSkill {
  const CloudSkill({
    required this.name,
    required this.version,
    required this.description,
    this.author = '',
    this.hasManifest = false,
  });
  final String name;
  final String version;
  final String description;
  final String author;
  final bool hasManifest;
}

class CloudSkillPackage {
  const CloudSkillPackage(this.skillMd, this.manifestYaml);
  final String skillMd;
  final String? manifestYaml;
}

class CloudSkillException implements Exception {
  CloudSkillException(this.message);
  final String message;
  @override
  String toString() => message;
}

final _safeName = RegExp(r'^[a-z0-9][a-z0-9-]{1,40}$');
const _maxBytes = 64 * 1024;

/// Downloads skill packages: from the public Firestore collection `cloud_skills` (works on the free
/// plan) or, if that is empty, from Firebase Storage. The catalog is public, read-only text:
///   skills/index.json                  [{name, version, description, author, manifest}]
///   skills/<name>/SKILL.md
///   skills/<name>/manifest.yaml        (optional)
/// Nothing here installs or runs anything: the result goes through the normal import
/// preview, where the user sees the tools the skill wants and installs it switched OFF.
class SkillCloud {
  SkillCloud(this.bucket, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              responseType: ResponseType.plain,
            ),
          );
  final String bucket;
  final Dio _dio;

  String _url(String path) =>
      'https://firebasestorage.googleapis.com/v0/b/$bucket/o/${Uri.encodeComponent(path)}?alt=media';

  Future<String> _get(String path) async {
    try {
      final r = await _dio.get<String>(_url(path));
      final body = r.data ?? '';
      if (utf8.encode(body).length > _maxBytes) {
        throw CloudSkillException('That file is too large to be a skill.');
      }
      return body;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == 404) {
        throw CloudSkillException('Not found in the cloud catalog.');
      }
      if (code == 403 || code == 401) {
        throw CloudSkillException(
          'The cloud catalog is not readable (check the Storage rules).',
        );
      }
      throw CloudSkillException('Could not reach the cloud catalog.');
    }
  }

  String get _project => bucket.split('.').first;
  String get _fs => 'https://firestore.googleapis.com/v1/projects/$_project/databases/(default)/documents/cloud_skills';

  static String _f(Map f, String k) => '${(f[k] as Map?)?['stringValue'] ?? ''}';

  Future<List<CloudSkill>?> _fsCatalog() async {
    try {
      // Every page, so a catalog of more than 100 skills is listed in full.
      final docs = <dynamic>[];
      String? token;
      for (var page = 0; page < 20; page++) {
        final r = await _dio.get<String>('$_fs?pageSize=100${token == null ? '' : '&pageToken=${Uri.encodeQueryComponent(token)}'}');
        final j = jsonDecode(r.data ?? '{}') as Map;
        docs.addAll((j['documents'] as List?) ?? const []);
        token = j['nextPageToken'] as String?;
        if (token == null || token.isEmpty) break;
      }
      if (docs.isEmpty) return null;
      final out = <CloudSkill>[];
      for (final d in docs) {
        final f = (d as Map)['fields'] as Map? ?? {};
        final name = _f(f, 'name');
        if (!_safeName.hasMatch(name)) continue;
        out.add(CloudSkill(
          name: name,
          version: _f(f, 'version').isEmpty ? '?' : _f(f, 'version'),
          description: _f(f, 'description'),
          author: _f(f, 'author'),
          hasManifest: _f(f, 'manifest').isNotEmpty,
        ));
      }
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
  }

  Future<CloudSkillPackage?> _fsFetch(CloudSkill s) async {
    try {
      final r = await _dio.get<String>('$_fs/${s.name}');
      final f = (jsonDecode(r.data ?? '{}') as Map)['fields'] as Map? ?? {};
      final md = _f(f, 'body');
      if (md.isEmpty || utf8.encode(md).length > _maxBytes) return null;
      final mf = _f(f, 'manifest');
      return CloudSkillPackage(md, mf.isEmpty ? null : mf);
    } catch (_) {
      return null;
    }
  }

  Future<List<CloudSkill>> catalog() async {
    final fromFs = await _fsCatalog();
    if (fromFs != null) return fromFs;
    final body = await _get('skills/index.json');
    final Object? j;
    try {
      j = jsonDecode(body);
    } catch (_) {
      throw CloudSkillException('The catalog is not valid JSON.');
    }
    if (j is! List) throw CloudSkillException('The catalog has the wrong shape.');
    final out = <CloudSkill>[];
    for (final e in j) {
      if (e is! Map) continue;
      final name = '${e['name'] ?? ''}';
      if (!_safeName.hasMatch(name)) continue;
      out.add(
        CloudSkill(
          name: name,
          version: '${e['version'] ?? '?'}',
          description: '${e['description'] ?? ''}',
          author: '${e['author'] ?? ''}',
          hasManifest: e['manifest'] == true,
        ),
      );
    }
    return out;
  }

  Future<CloudSkillPackage> fetch(CloudSkill s) async {
    if (!_safeName.hasMatch(s.name)) {
      throw CloudSkillException('Invalid skill name.');
    }
    final viaFs = await _fsFetch(s);
    if (viaFs != null) return viaFs;
    final md = await _get('skills/${s.name}/SKILL.md');
    String? mf;
    if (s.hasManifest) {
      try {
        mf = await _get('skills/${s.name}/manifest.yaml');
      } on CloudSkillException {
        mf = null;
      }
    }
    return CloudSkillPackage(md, mf);
  }
}

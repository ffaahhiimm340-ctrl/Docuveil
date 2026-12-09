import 'dart:async';
import 'dart:io';

import 'package:docuveil/data/derived_state.dart';
import 'package:docuveil/data/open_file.dart';
import 'package:docuveil/data/sample_data.dart';
import 'package:docuveil/data/vault.dart';
import 'package:docuveil/data/watcher.dart';
import 'package:docuveil/data/intake.dart' show Intake;
import 'package:docuveil_engine/docuveil_engine.dart' show DocType, ExtractedDoc;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('FileOpener', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('docuveil_open'));
    tearDown(() {
      FileOpener.launcherForTest = null;
      tmp.deleteSync(recursive: true);
    });

    test('no path: says there is no file, does not try to launch', () async {
      var launched = false;
      FileOpener.launcherForTest = (_) async {
        launched = true;
        return const OpenResult(OpenOutcome.opened, 'x');
      };
      final r = await FileOpener.open(null);
      expect(r.outcome, OpenOutcome.noFile);
      expect(launched, isFalse);
    });

    test('missing file: names the path and does not launch', () async {
      final path = p.join(tmp.path, 'gone.pdf');
      final r = await FileOpener.open(path);
      expect(r.outcome, OpenOutcome.missing);
      expect(r.message, contains(path));
    });

    test('existing file is handed to the launcher', () async {
      final f = File(p.join(tmp.path, 'a.txt'))..writeAsStringSync('hi');
      String? got;
      FileOpener.launcherForTest = (path) async {
        got = path;
        return const OpenResult(OpenOutcome.opened, 'Opened.');
      };
      final r = await FileOpener.open(f.path);
      expect(r.ok, isTrue);
      expect(got, f.path);
    });

    test('a launcher failure is reported, not thrown', () async {
      final f = File(p.join(tmp.path, 'a.txt'))..writeAsStringSync('hi');
      FileOpener.launcherForTest = (_) async => throw StateError('boom');
      final r = await FileOpener.open(f.path);
      expect(r.outcome, OpenOutcome.failed);
    });
  });

  group('Derived alerts', () {
    setUp(() {
      Vault.detach();
      Vault.unreadable = false;
      Vault.samplesChoice = null;
      Vault.docs.value = demoDocs();
      Watcher.missing.value = const [];
      Derived.instance.bind();
    });

    test('snapshot is cached until an input changes', () {
      final a = Derived.instance.snapshot;
      expect(identical(a, Derived.instance.snapshot), isTrue);
      Vault.docs.value = [...Vault.docs.value];
      expect(identical(a, Derived.instance.snapshot), isFalse);
    });

    test('listeners hear about a moved file, once', () async {
      var calls = 0;
      void l() => calls++;
      Derived.instance.addListener(l);
      addTearDown(() => Derived.instance.removeListener(l));
      final before = SampleData.alerts.length;
      final doc = Vault.docs.value.first;
      Watcher.missing.value = [MissingFile(doc, r'C:\gone\x.pdf')];
      Vault.docs.value = [...Vault.docs.value]; // two inputs in one frame
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      expect(SampleData.alerts.length, before + 1);
      expect(SampleData.alerts.any((a) => a.title.contains('moved or deleted')), isTrue);
    });

    test('an alert whose paper is gone loses its link instead of opening another paper', () {
      final doc = Vault.docs.value.first;
      Watcher.missing.value = [MissingFile(doc, r'C:\gone\x.pdf')];
      Vault.setSamplesChoice(false); // hides the sample papers
      final moved = SampleData.alerts.firstWhere((a) => a.title.contains('moved or deleted'));
      expect(moved.paperId, isNull);
    });
  });

  test('a paper added with a source file keeps that path on its copy', () async {
    Vault.detach();
    Vault.docs.value = demoDocs();
    final tmp = Directory.systemTemp.createTempSync('docuveil_src');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final f = File(p.join(tmp.path, 'm.txt'))..writeAsStringSync('x');
    const doc = ExtractedDoc(id: 'own-1', type: DocType.pan, fields: {'name': 'Asha Rajesh Verma'});
    await Vault.add(VaultDoc(doc, 'Laptop', sourcePath: f.path, sha256: 'abc', fileName: 'm.txt'));
    Derived.instance.invalidate();
    final paths = SampleData.allSources.expand((s) => s.copies).map((c) => c.sourcePath);
    expect(paths, contains(f.path));
    expect(Intake.readable, isNotEmpty);
  });
}

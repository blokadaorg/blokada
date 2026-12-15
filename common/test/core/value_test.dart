import 'package:common/src/core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tools.dart';

void main() {
  group("NullableAsyncValue", () {
    test("basic", () async {
      await withTrace((m) async {
        final subject = TestValue(onLoad: (m) async => "ok");
        await subject.fetch(Markers.testing);
        expect(await subject.now(), "ok");
      });
    });

    test("fetchRetriesAfterFailedSave", () async {
      await withTrace((m) async {
        var failSave = true;
        final subject = TestValue(onLoad: (m) async => "ok");
        subject.save = (m, value) async {
          if (failSave) throw Exception("save failed");
        };

        await expectLater(subject.fetch(m), throwsException);
        expect(subject.present, isNull);

        failSave = false;
        // Before the fix this waited forever on a stuck _resolving flag.
        expect(await subject.fetch(m).timeout(const Duration(seconds: 1)), "ok");
        expect(await subject.now(), "ok");
      });
    });

    test("changeAfterAFailedSaveIsSaved", () async {
      await withTrace((m) async {
        var failSave = false;
        String? saved;
        final subject = TestValue(onLoad: (m) async => "old");
        subject.save = (m, value) async {
          if (failSave) throw Exception("save failed");
          saved = value;
        };
        await subject.fetch(m);

        failSave = true;
        await expectLater(subject.change(m, "new"), throwsException);

        failSave = false;
        await subject.change(m, "new");
        expect(saved, "new");
        await subject.change(m, "newer");
        expect(saved, "newer");
        expect(await subject.fetch(m), "newer");
      });
    });

    // test("failing", () async {
    //   final subject = TestValue(onLoad: () => throw Exception("fail"));
    //   try {
    //     await subject.fetch();
    //   } catch (e) {
    //     print("Caught $e");
    //   }
    //   expect(subject.now, "ok");
    // });
  });

  group("AsyncValue", () {
    test("fetchRetriesAfterFailedSave", () async {
      await withTrace((m) async {
        var failSave = true;
        final subject = TestAsyncValue(onLoad: (m) async => "ok");
        subject.save = (m, value) async {
          if (failSave) throw Exception("save failed");
        };

        await expectLater(subject.fetch(m), throwsException);
        expect(subject.present, isNull);

        failSave = false;
        expect(await subject.fetch(m).timeout(const Duration(seconds: 1)), "ok");
        expect(await subject.now(), "ok");
      });
    });

    test("fetchRetriesAfterFailedLoad", () async {
      await withTrace((m) async {
        var failLoad = true;
        final subject = TestAsyncValue(
          onLoad: (m) async {
            if (failLoad) throw Exception("load failed");
            return "ok";
          },
        );

        await expectLater(subject.fetch(m), throwsException);

        failLoad = false;
        expect(await subject.fetch(m).timeout(const Duration(seconds: 1)), "ok");
      });
    });

    test("changeAfterAFailedSaveIsSaved", () async {
      await withTrace((m) async {
        var failSave = false;
        String? saved;
        final subject = TestAsyncValue(onLoad: (m) async => "old");
        subject.save = (m, value) async {
          if (failSave) throw Exception("save failed");
          saved = value;
        };
        await subject.fetch(m);

        failSave = true;
        await expectLater(subject.change(m, "new"), throwsException);

        failSave = false;
        await subject.change(m, "new");
        expect(saved, "new");
        await subject.change(m, "newer");
        expect(saved, "newer");
        expect(await subject.fetch(m), "newer");
      });
    });
  });
}

class TestAsyncValue extends AsyncValue<String> {
  TestAsyncValue({required Future<String> Function(Marker m) onLoad}) {
    load = onLoad;
  }
}

class TestValue extends NullableAsyncValue<String> {
  final Future<String> Function(Marker m) onLoad;

  TestValue({required this.onLoad}) {
    load = onLoad;
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/main.dart';
import 'package:utopia_app/models/university_model.dart';

void main() {
  tearDown(() {
    U.clearCachedUniversity(notify: false);
  });

  group('University selection state (U)', () {
    test('starts in a not-selected state with isAditya false', () {
      U.clearCachedUniversity(notify: false);

      expect(U.cachedUniversityId, isEmpty);
      expect(U.cachedUniversityName, isEmpty);
      expect(U.hasSelectedUniversity, isFalse);
      expect(U.isAditya, isFalse);
    });

    test('setCachedUniversity updates state and notifies listeners on change', () {
      U.clearCachedUniversity(notify: false);
      var notifications = 0;
      void listener() => notifications++;
      U.universityNotifier.addListener(listener);
      addTearDown(() => U.universityNotifier.removeListener(listener));

      U.setCachedUniversity('aditya-university', 'Aditya University');

      expect(U.hasSelectedUniversity, isTrue);
      expect(U.cachedUniversityId, 'aditya-university');
      expect(U.cachedUniversityName, 'Aditya University');
      expect(U.isAditya, isTrue);
      expect(notifications, 1);

      // Setting identical values does not emit a duplicate notification
      U.setCachedUniversity('aditya-university', 'Aditya University');
      expect(notifications, 1);

      // Switching to a non-Aditya university updates isAditya to false
      U.setCachedUniversity('other-uni', 'Other University');
      expect(U.hasSelectedUniversity, isTrue);
      expect(U.isAditya, isFalse);
      expect(notifications, 2);

      // Clearing returns to the not-selected state
      U.clearCachedUniversity();
      expect(U.hasSelectedUniversity, isFalse);
      expect(U.isAditya, isFalse);
      expect(notifications, 3);
    });
  });

  group('UniversityModel.isAditya', () {
    test('detects Aditya campuses and excludes other universities', () {
      final aditya = UniversityModel(
        id: 'aditya-university',
        name: 'Aditya University',
        shortName: 'AU',
      );
      final other = UniversityModel(
        id: 'jntuk',
        name: 'JNTUK Kakinada',
        shortName: 'JNTUK',
      );

      expect(aditya.isAditya, isTrue);
      expect(other.isAditya, isFalse);
    });
  });
}

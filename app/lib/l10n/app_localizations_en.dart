// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class LEn extends L {
  LEn([String locale = 'en']) : super(locale);

  @override
  String get navHome => 'Home';

  @override
  String get navMedia => 'Media';

  @override
  String get navDownloads => 'Downloads';

  @override
  String get navServers => 'Servers';

  @override
  String get navNetwork => 'Network';

  @override
  String get navSettings => 'Settings';

  @override
  String get navSearch => 'Search';

  @override
  String get searchHint => 'Search services, tabs and actions';

  @override
  String searchNothing(String query) {
    return 'Nothing matches “$query”';
  }

  @override
  String goTo(String tab) {
    return 'Go to $tab';
  }

  @override
  String get lockTitle => 'Labrador is locked';

  @override
  String get lockFailed => 'That didn’t work. Try again.';

  @override
  String get unlock => 'Unlock';

  @override
  String statusAllUp(int count) {
    return 'All $count up';
  }

  @override
  String statusSomeUp(int up, int total) {
    return '$up of $total up';
  }

  @override
  String get statusNone => 'No services yet';
}

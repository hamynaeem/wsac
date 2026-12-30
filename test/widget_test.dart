import 'package:flutter_test/flutter_test.dart';
import 'package:wsac/core/constants/app_constants.dart';

void main() {
  test('WSAC metadata is initialized', () {
    expect(AppConstants.appShortName, 'WSAC');
    expect(AppConstants.defaultBackupDestination, r'D:\AutomationBackups');
  });
}

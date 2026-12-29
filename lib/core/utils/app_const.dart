import 'dart:io' show Platform;
import 'package:package_info_plus/package_info_plus.dart';

class AppConst {
  static const userAgentAppName = "ONT-Plus";
  static const platformNameAndroid = "Android";
  static const platformNameIOS = "iOS";
  static const reportErrorEmail = "opennutritracker-dev@pm.me";
  /// This build's source, as the GPL asks of anyone shipping it.
  static const sourceCodeUrl = "https://github.com/MCsumz/ONT-Plus";

  /// The original project ONT+ is built on.
  static const upstreamSourceCodeUrl =
      "https://github.com/simonoppowa/OpenNutriTracker";

  /// Who made the ONT+ additions; the rest of the app is upstream's work.
  static const plusAuthorName = "Marcell Marko";
  static const plusAuthorUrl = "https://github.com/MCsumz";
  static const plusAuthorHandle = "github.com/MCsumz";

  /// Where ONT+ is downloaded: the newest release on GitHub.
  static const releasesUrl = "$sourceCodeUrl/releases/latest";

  // Support page links (#1536). Every one opens outside the app.
  static const appStoreUrl = "https://apps.apple.com/app/id6451490901";

  /// The App Store's write-a-review form. iOS only: Play has no documented
  /// review-form link, so Android opens [playStoreUrl] instead (#1531).
  static const appStoreReviewUrl = "$appStoreUrl?action=write-review";
  static const playStoreUrl =
      "https://play.google.com/store/apps/details?id=com.opennutritracker.ont.opennutritracker";
  static const translateUrl = "$sourceCodeUrl/tree/main/lib/l10n";
  /// Where to leave a donation. Empty: the Support page does not offer one.
  static const donateUrl = "https://www.paypal.me/MCsumzz";
  static const newIssueUrl = "$sourceCodeUrl/issues/new/choose";
  static const contributingUrl = "$sourceCodeUrl/blob/main/CONTRIBUTING.md";

  static Future<String> getVersionNumber() async {
    PackageInfo packageInfo = await PackageInfo.fromPlatform();
    return packageInfo.version;
  }

  static String getPlatformName() {
    if (Platform.isAndroid) {
      return platformNameAndroid;
    } else if (Platform.isIOS) {
      return platformNameIOS;
    } else {
      return "";
    }
  }

  static Future<String> getUserAgentString() async {
    final versionNumber = await getVersionNumber();
    final platformVersion = getPlatformName();
    return '$userAgentAppName - $platformVersion - Version $versionNumber - $sourceCodeUrl';
  }
}

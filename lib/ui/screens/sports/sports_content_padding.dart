import 'package:flutter/material.dart';

import '../../../preference/preference_constants.dart';
import '../../../preference/user_preferences.dart';
import '../../widgets/bottom_nav/bottom_navbar.dart';
import '../../widgets/navigation_layout.dart';
import '../../widgets/top_toolbar.dart';

EdgeInsets sportsContentPadding(BuildContext context, UserPreferences prefs) {
  final safe = MediaQuery.paddingOf(context);
  final navbar = NavigationLayout.sanitizeNavbarPosition(
    prefs.get(UserPreferences.navbarPosition),
  );
  final toolbar = navbar == NavbarPosition.top
      ? TopToolbar.baseHeightFor(context)
      : 0.0;
  final gutter = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 36.0;
  return EdgeInsets.fromLTRB(
    safe.left + (navbar == NavbarPosition.left ? 104 : gutter),
    safe.top + toolbar + 16,
    safe.right + gutter,
    bottomNavContentPadding(context, 32),
  );
}

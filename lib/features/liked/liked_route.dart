import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../../core/routing/app_routes.dart';

/// Opens the Liked tab from anywhere.
///
/// Exposed for the Home heart button that will be built in a later task.
void openLikedTab(BuildContext context) => context.go(AppRoutes.liked);

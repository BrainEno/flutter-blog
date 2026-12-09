import 'package:belog/core/config/app_limits.dart';

/// How many categories the catalog asks for in one request.
///
/// The API caps `limit` at 100 and offers no total, so the catalog is one page:
/// a full page means "there may be more", not "this is everything".
const int kCategoryListLimit = AppLimits.categoryListLimit;

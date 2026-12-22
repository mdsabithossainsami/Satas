/// The public edition asks for neither Accessibility nor Notification access, because Google Play Protect blocks APKs with
/// those when they come from a browser or a chat. What needs them (reel counter, locking other apps, notification counts,
/// listening stats) is left out.
const bool kFamily = true;

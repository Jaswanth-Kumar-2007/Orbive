/// Mirror of the native privacy-mode switch, readable at once from anywhere. The native side is the source of truth
/// (receivers and services check it when the app is closed); this copy is refreshed whenever the app learns the state.
class PrivacyFlag {
  static bool on = false;
}

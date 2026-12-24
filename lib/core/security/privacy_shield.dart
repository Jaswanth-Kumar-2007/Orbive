import '../providers/ai_provider.dart';

/// The last gate before anything reaches an AI provider. It runs on every request, whatever the
/// feature, and cannot be switched off.
///
/// - Payment data is removed for good: card numbers, CVV, PINs, one-time codes, UPI IDs, bank
///   account numbers, IFSC codes. The AI never sees them and nothing restores them.
/// - Identity numbers (Aadhaar, PAN) are removed for good.
/// - Phone numbers and e-mail addresses are replaced by a placeholder such as ⟦phone1⟧. The AI can
///   still say "call ⟦phone1⟧"; the phone swaps the real value back in only when it runs the tool
///   on this device. The real value is never sent.
class PrivacyShield {
  PrivacyShield._();
  static final PrivacyShield instance = PrivacyShield._();

  final Map<String, String> _vault = {};
  final Map<String, String> _reverse = {};
  int _n = 0;

  static final _card = RegExp(r'\b(?:\d[ -]?){13,19}\b');
  static final _secretWord = RegExp(
    r'\b(cvv2?|cvc|cid|security code|upi\s*pin|atm\s*pin|mpin|m-pin|pin|otp|one[- ]time (?:password|code)|verification code|passcode|password|passwd)\b\D{0,24}?(\d{3,8}|[A-Za-z0-9@#$%^&*!]{6,})',
    caseSensitive: false,
  );
  static final _codeFirst = RegExp(r'\b\d{4,8}\b(?=[^\n.]{0,40}\b(?:otp|one[- ]time|verification code|is your code|security code)\b)', caseSensitive: false);
  static final _upi = RegExp(
    r'\b[\w.\-]{2,}@(?:ok(?:axis|sbi|hdfcbank|icici)|ybl|ibl|axl|paytm|upi|apl|sbi|hdfcbank|icici|axisbank|kotak|pnb|boi|cnrb|fbl|idfcbank|pay|ptyes|ptaxis|pthdfc|ptsbi|waicici|wahdfcbank|airtel|jio|freecharge|mbk|postbank|rbl|yesbank|barodampay|unionbank|centralbank)\b',
    caseSensitive: false,
  );
  static final _ifsc = RegExp(r'\b[A-Z]{4}0[A-Z0-9]{6}\b');
  static final _acctNear = RegExp(r'\b(?:a/c|acct?|account)(?:\s*(?:no|number|num|#))?\.?\s*[:\-]?\s*(\d[\d -]{7,22}\d)', caseSensitive: false);
  static final _aadhaar = RegExp(r'\b\d{4}\s\d{4}\s\d{4}\b');
  static final _pan = RegExp(r'\b[A-Z]{5}\d{4}[A-Z]\b');
  static final _email = RegExp(r'\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b');
  static final _phone = RegExp(r'(?<![\d.])(?:\+?\d{1,3}[ -]?)?(?:\(?\d{2,5}\)?[ -]?)?\d{3,5}[ -]?\d{4,6}(?![\d])');
  static final _token = RegExp(r'⟦(?:phone|email)\d+⟧');

  bool _luhn(String digits) {
    var sum = 0;
    var alt = false;
    for (var i = digits.length - 1; i >= 0; i--) {
      var d = digits.codeUnitAt(i) - 48;
      if (alt) {
        d *= 2;
        if (d > 9) d -= 9;
      }
      sum += d;
      alt = !alt;
    }
    return sum % 10 == 0;
  }

  String _hide(String kind, String value) {
    final key = '$kind:${value.replaceAll(RegExp(r'[\s-]'), '').toLowerCase()}';
    final have = _reverse[key];
    if (have != null) return have;
    final t = '⟦$kind${++_n}⟧';
    _vault[t] = value;
    _reverse[key] = t;
    if (_vault.length > 400) {
      final old = _vault.keys.first;
      _vault.remove(old);
      _reverse.removeWhere((_, v) => v == old);
    }
    return t;
  }

  /// Text that is safe to send to an AI provider.
  String redact(String text) {
    if (text.isEmpty) return text;
    var t = text;
    t = t.replaceAllMapped(_upi, (_) => '[payment id removed]');
    t = t.replaceAllMapped(_secretWord, (m) => '${m[1]} [removed]');
    t = t.replaceAllMapped(_codeFirst, (_) => '[code removed]');
    t = t.replaceAllMapped(_acctNear, (m) => m[0]!.replaceFirst(m[1]!, '[account removed]'));
    t = t.replaceAllMapped(_ifsc, (_) => '[bank code removed]');
    t = t.replaceAllMapped(_card, (m) {
      final digits = m[0]!.replaceAll(RegExp(r'[ -]'), '');
      return digits.length >= 13 && digits.length <= 19 && _luhn(digits) ? '[card removed]' : m[0]!;
    });
    t = t.replaceAllMapped(_aadhaar, (_) => '[id number removed]');
    t = t.replaceAllMapped(_pan, (_) => '[id number removed]');
    t = t.replaceAllMapped(_email, (m) => _hide('email', m[0]!));
    t = t.replaceAllMapped(_phone, (m) {
      final digits = m[0]!.replaceAll(RegExp(r'\D'), '');
      return digits.length >= 8 && digits.length <= 15 ? _hide('phone', m[0]!) : m[0]!;
    });
    return t;
  }

  dynamic redactJson(dynamic v) {
    if (v is String) return redact(v);
    if (v is List) return [for (final e in v) redactJson(e)];
    if (v is Map) return {for (final e in v.entries) e.key: redactJson(e.value)};
    return v;
  }

  List<ChatMessage> shieldMessages(List<ChatMessage> ms) => [
    for (final m in ms)
      switch (m.role) {
        ChatRole.user => ChatMessage.user(redact(m.text)),
        ChatRole.model => ChatMessage.model(redact(m.text), toolCalls: m.toolCalls, raw: m.raw, rawFrom: m.rawFrom),
        ChatRole.tool => ChatMessage.tool(
            m.toolName ?? '',
            (redactJson(m.toolResult ?? const <String, dynamic>{}) as Map).cast<String, dynamic>(),
            toolCallId: m.toolCallId,
          ),
      },
  ];

  /// Put the real phone number / address back, locally, just before a tool runs on this phone.
  String restore(String text) => text.replaceAllMapped(_token, (m) => _vault[m[0]!] ?? m[0]!);

  dynamic restoreJson(dynamic v) {
    if (v is String) return restore(v);
    if (v is List) return [for (final e in v) restoreJson(e)];
    if (v is Map) return {for (final e in v.entries) e.key: restoreJson(e.value)};
    return v;
  }
}

/// Screens whose contents must never be read out to an AI: payment apps, banks, and any screen
/// that is asking for card details, a PIN or an OTP.
class ProtectedScreen {
  ProtectedScreen._();

  static final _pkg = RegExp(
    r'(phonepe|paisa|nbu\.paisa|paytm|bhim|upi|razorpay|payu|mobikwik|freecharge|cred\.club|bank|hdfc|icici|axis|kotak|sbi|yono|wallet|gpay|amazonpay|billdesk|cashfree|stripe|paypal)',
    caseSensitive: false,
  );
  static final _words = RegExp(
    r'\b(cvv|cvc|card number|expiry|valid thru|upi pin|enter pin|enter your pin|mpin|net ?banking|debit card|credit card|proceed to pay|pay now|payment method|add money|enter otp|one[- ]time password|bank account|ifsc)\b',
    caseSensitive: false,
  );

  /// A short reason when the screen must not be shared, or null.
  static String? check(String package, Iterable<String> labels) {
    if (_pkg.hasMatch(package)) return 'This is a payment or banking app.';
    var hits = 0;
    for (final l in labels) {
      if (_words.hasMatch(l)) hits++;
      if (hits >= 2) return 'This screen is asking for payment details.';
    }
    return null;
  }
}

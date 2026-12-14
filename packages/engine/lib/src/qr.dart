/// What a QR code holds, worked out from its text. Only the kind and a short
/// label are kept: never a Wi-Fi password or the personal data inside an
/// Aadhaar QR code.
enum QrKind { payment, link, wifi, contact, phone, email, sms, location, aadhaar, text }

class QrInfo {
  const QrInfo(this.kind, this.label);
  final QrKind kind;

  /// Who is paid, the website, the network name...; empty when none.
  final String label;

  bool get isPayment => kind == QrKind.payment;

  String get kindName => switch (kind) {
        QrKind.payment => 'Payment (UPI)',
        QrKind.link => 'Website link',
        QrKind.wifi => 'Wi-Fi network',
        QrKind.contact => 'Contact card',
        QrKind.phone => 'Phone number',
        QrKind.email => 'Email',
        QrKind.sms => 'Text message',
        QrKind.location => 'Location',
        QrKind.aadhaar => 'Aadhaar QR code',
        QrKind.text => 'Text',
      };
}

String _param(String query, String key) {
  for (final part in query.split('&')) {
    final i = part.indexOf('=');
    if (i > 0 && part.substring(0, i).toLowerCase() == key) {
      try {
        return Uri.decodeQueryComponent(part.substring(i + 1)).trim();
      } catch (_) {
        return part.substring(i + 1).trim();
      }
    }
  }
  return '';
}

String _field(String s, String key) {
  final m = RegExp('(?:^|[;:])$key:([^;]*)', caseSensitive: false).firstMatch(s);
  return m == null ? '' : m.group(1)!.trim();
}

QrInfo classifyQr(String raw) {
  final s = raw.trim();
  final lower = s.toLowerCase();

  // UPI: upi://pay?pa=name@bank&pn=Shop&am=...
  if (lower.startsWith('upi://')) {
    final q = s.contains('?') ? s.substring(s.indexOf('?') + 1) : '';
    final pn = _param(q, 'pn');
    return QrInfo(QrKind.payment, pn.isNotEmpty ? pn : _param(q, 'pa'));
  }
  // Bharat QR / EMVCo merchant codes start with "000201"; tag 59 is the name.
  if (s.startsWith('000201')) {
    final m = RegExp(r'59(\d\d)').allMatches(s);
    for (final x in m) {
      final len = int.parse(x.group(1)!);
      final start = x.end;
      if (start + len <= s.length) return QrInfo(QrKind.payment, s.substring(start, start + len).trim());
    }
    return const QrInfo(QrKind.payment, '');
  }
  // Aadhaar QR: the secure one is one long number; the old one is XML.
  if (RegExp(r'^\d{200,}$').hasMatch(s) || lower.contains('<printletterbarcodedata')) {
    return const QrInfo(QrKind.aadhaar, '');
  }
  if (lower.startsWith('wifi:')) return QrInfo(QrKind.wifi, _field(s.substring(5), 'S'));
  if (lower.startsWith('begin:vcard')) {
    final m = RegExp(r'^FN[^:]*:(.*)$', multiLine: true, caseSensitive: false).firstMatch(s);
    return QrInfo(QrKind.contact, m?.group(1)?.trim() ?? '');
  }
  if (lower.startsWith('mecard:')) return QrInfo(QrKind.contact, _field(s.substring(7), 'N'));
  if (lower.startsWith('tel:')) return const QrInfo(QrKind.phone, '');
  if (lower.startsWith('mailto:') || lower.startsWith('matmsg:')) return const QrInfo(QrKind.email, '');
  if (lower.startsWith('smsto:') || lower.startsWith('sms:')) return const QrInfo(QrKind.sms, '');
  if (lower.startsWith('geo:')) return const QrInfo(QrKind.location, '');
  final url = Uri.tryParse(s);
  if (url != null && (url.scheme == 'http' || url.scheme == 'https') && url.host.isNotEmpty) {
    // Payment links from UPI apps.
    final host = url.host.toLowerCase();
    final pay = url.queryParameters.containsKey('pa') ||
        RegExp(r'(^|\.)(paytm|phonepe|gpay|pay\.google|bhimupi|razorpay|payu|instamojo|cashfree)\.')
            .hasMatch('$host.');
    if (pay) {
      final pn = url.queryParameters['pn'] ?? '';
      return QrInfo(QrKind.payment, pn.isNotEmpty ? pn : host);
    }
    return QrInfo(QrKind.link, host.startsWith('www.') ? host.substring(4) : host);
  }
  return const QrInfo(QrKind.text, '');
}

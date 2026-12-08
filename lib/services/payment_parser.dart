import '../models/account_model.dart';
import '../models/category_model.dart';
import '../models/detected_payment_model.dart';

class PaymentParser {
  // Priority 1: Labeled amount such as "Monto: ¤. 3.59", "Monto: Q. 150.00", "Total: $12.00"
  static final RegExp _labeledAmountRegex = RegExp(
    r'(?:monto|valor|total|consumo\s+por|compra\s+por|pagaste|pago\s+de)\s*:?\s*(GTQ|USD|US\$|Q\.?|\$\.?|¤\.?)?\s*(\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  // Priority 2: Currency symbol directly before amount such as "Q85.00", "¤. 3.59", "$10.00", "GTQ 200.00"
  static final RegExp _amountWithSymbolRegex = RegExp(
    r'(?:(GTQ|USD|US\$|Q\.?|\$\.?|¤\.?)\s*)(\d{1,3}(?:,\d{3})*(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  // Card or Account 4 digits: "con la cuenta 2171", "tarjeta *2171", "•••• 2171", "terminada en 2171"
  static final RegExp _cardLast4Regex = RegExp(
    r'(?:[•*xX#]{1,4}\s*|\bterminada\s+en\s+[•*xX#\s]*|\b(?:con\s+la\s+|de\s+la\s+)?cuenta\s+(?:no\.?\s*)?[•*xX#\s]*|\btarjeta\s+(?:de\s+)?(?:credito\s+|crédito\s+|debito\s+|débito\s+)?(?:no\.?\s*)?[•*xX#\s]*|\bt\.?c\.?\s*[•*xX#\s]*)(\d{4})\b',
    caseSensitive: false,
  );

  // Labeled merchant/locality such as "Localidad: STEAMGAMES.COM 4259522 BELLEVUE US"
  static final RegExp _labeledMerchantRegex = RegExp(
    r'(?:localidad|comercio|establecimiento|lugar)\s*:\s*([^\n\r]+?)(?=\s+(?:monto\b|no\.?\s*aut|fecha\b|hora\b|banco\b|consumo\b)|$)',
    caseSensitive: false,
  );

  // Unlabeled merchant in body such as "en GASOLINERA SHELL con tarjeta"
  static final RegExp _merchantInBodyRegex = RegExp(
    r'\ben\s+([A-Za-z0-9ÁÉÍÓÚÑáéíóúñ&\-\.\*\s]{2,36}?)(?=\s+(?:con\b|el\b|por\b|tarjeta\b|cuenta\b|t\.c\.|aut|ref|fecha|hora|\d{2}[\/\-]\d{2})|[,\.;]|$)',
    caseSensitive: false,
  );

  static DetectedPaymentModel? parse({
    required String id,
    required String source,
    required String packageName,
    required String title,
    required String body,
    required DateTime timestamp,
    required List<AccountModel> accounts,
    required List<CategoryModel> expenseCategories,
    required String defaultCurrency,
  }) {
    final cleanTitle = title.trim();
    final cleanBody = _deduplicateRepeatedText(body.trim());
    final fullText = '$cleanTitle $cleanBody'.trim();
    if (fullText.isEmpty) return null;

    // 1. Extract Card Last 4 Digits
    String? cardLast4;
    final cardMatch = _cardLast4Regex.firstMatch(fullText);
    if (cardMatch != null) {
      cardLast4 = cardMatch.group(1);
    }

    // 2. Extract Merchant / Commerce Name
    final merchant = _extractMerchant(
      source: source,
      title: cleanTitle,
      body: cleanBody,
    );

    // 3. Match Account (by last 4 digits, by account name in text, or default account)
    final matchedAccount = _matchAccount(
      accounts: accounts,
      cardLast4: cardLast4,
      fullText: fullText,
      isWallet: source == 'google_wallet',
    );

    // 4. Extract Currency & Amount
    String currency = defaultCurrency;
    double? amount;
    String rawCurrencySymbol = '';

    final labeledMatch = _labeledAmountRegex.firstMatch(fullText);
    if (labeledMatch != null) {
      rawCurrencySymbol = (labeledMatch.group(1) ?? '').trim().toUpperCase();
      final rawNumber = (labeledMatch.group(2) ?? '').replaceAll(',', '');
      amount = double.tryParse(rawNumber);
    }

    if (amount == null || amount <= 0) {
      final symbolMatch = _amountWithSymbolRegex.firstMatch(fullText);
      if (symbolMatch != null) {
        rawCurrencySymbol = (symbolMatch.group(1) ?? '').trim().toUpperCase();
        final rawNumber = (symbolMatch.group(2) ?? '').replaceAll(',', '');
        amount = double.tryParse(rawNumber);
      }
    }

    if (amount == null || amount <= 0) return null;

    if (rawCurrencySymbol.contains('USD') || rawCurrencySymbol.contains('\$')) {
      currency = 'USD';
    } else if (rawCurrencySymbol.contains('Q') ||
        rawCurrencySymbol.contains('GTQ')) {
      currency = 'GTQ';
    } else if (rawCurrencySymbol.contains('¤')) {
      currency = _resolveGenericCurrencySymbol(
        fullText: fullText,
        merchant: merchant,
        defaultCurrency: defaultCurrency,
      );
    } else if (_looksLikeUsdPurchase(fullText, merchant)) {
      currency = 'USD';
    }

    // 5. Infer Category & Subcategory from Merchant + Text
    final (catId, catName, subcat) = _inferCategoryAndSubcategory(
      text: '$merchant $fullText',
      expenseCategories: expenseCategories,
    );

    return DetectedPaymentModel(
      id: id,
      source: source,
      rawTitle: cleanTitle,
      rawBody: cleanBody,
      amount: amount,
      currency: currency,
      merchant: merchant,
      cardLast4: cardLast4,
      matchedAccountId: matchedAccount?.id,
      categoryId: catId,
      categoryName: catName,
      subcategory: subcat,
      detectedAt: timestamp,
    );
  }

  static String _deduplicateRepeatedText(String body) {
    if (body.isEmpty) return body;
    final lines = body
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return body.trim();

    final uniqueLines = <String>[];
    for (final line in lines) {
      if (!uniqueLines.contains(line)) {
        uniqueLines.add(line);
      }
    }
    var cleaned = uniqueLines.join('\n');

    // Also handle when the bank concatenates the exact same block twice on the same line
    final half = cleaned.length ~/ 2;
    if (cleaned.length > 40) {
      final firstHalf = cleaned.substring(0, half).trim();
      final secondHalf = cleaned.substring(half).trim();
      if (firstHalf == secondHalf) {
        cleaned = firstHalf;
      }
    }
    return cleaned;
  }

  static String _resolveGenericCurrencySymbol({
    required String fullText,
    required String merchant,
    required String defaultCurrency,
  }) {
    if (_looksLikeUsdPurchase(fullText, merchant)) {
      return 'USD';
    }
    return defaultCurrency;
  }

  static bool _looksLikeUsdPurchase(String fullText, String merchant) {
    final combined = '$merchant $fullText'.toUpperCase();
    // Visa/Mastercard ISO 8583 Locality ending in US country code (e.g. "BELLEVUE US", "MIAMI US")
    if (RegExp(r'\bUS\s*$').hasMatch(merchant.toUpperCase()) ||
        RegExp(r'\bUS\s*$').hasMatch(fullText.toUpperCase())) {
      return true;
    }
    const usdIndicators = [
      'STEAMGAMES',
      'STEAM PURCHASE',
      'AMAZON.COM',
      'AMZN.COM',
      'APPLE.COM/BILL',
      'PAYPAL',
      'PLAYSTATION',
      'XBOX',
      'MICROSOFT*',
      'EPIC GAMES',
      'RIOT GAMES',
      'BLIZZARD',
      'OPENAI',
      'ANTHROPIC',
      'CURSOR',
      'GITHUB',
      'BELLEVUE US',
      'MIAMI US',
      'CA US',
      'NY US',
      'TX US',
      'FL US',
    ];
    for (final item in usdIndicators) {
      if (combined.contains(item)) return true;
    }
    return false;
  }

  static String _extractMerchant({
    required String source,
    required String title,
    required String body,
  }) {
    // 1. Check explicit "Localidad:", "Comercio:", "Establecimiento:" in body (e.g. Banco GTC)
    final labeledMatch = _labeledMerchantRegex.firstMatch(body);
    if (labeledMatch != null) {
      var extracted = (labeledMatch.group(1) ?? '').trim();
      // Remove any repeated trailing "BANCO GTC:" if present on the same line
      final bankIdx = extracted.toUpperCase().indexOf('BANCO ');
      if (bankIdx > 0) {
        extracted = extracted.substring(0, bankIdx).trim();
      }
      // Clean multiple spaces
      extracted = extracted.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
      if (extracted.length >= 2) {
        return extracted;
      }
    }

    // 2. For Google Wallet, the notification title is usually the merchant name directly
    final cleanTitle = title.trim();
    if (source == 'google_wallet' &&
        cleanTitle.isNotEmpty &&
        !cleanTitle.toLowerCase().contains('google wallet') &&
        !cleanTitle.toLowerCase().contains('billetera') &&
        !cleanTitle.toLowerCase().contains('g pay') &&
        !cleanTitle.toLowerCase().contains('google pay') &&
        !cleanTitle.toLowerCase().contains('pago realizado') &&
        !cleanTitle.toLowerCase().contains('compra aprobada')) {
      return cleanTitle;
    }

    // 3. Check "en <MERCHANT>" pattern in body
    final bodyMatch = _merchantInBodyRegex.firstMatch(body);
    if (bodyMatch != null) {
      final extracted = bodyMatch.group(1)?.trim() ?? '';
      if (extracted.length >= 2) {
        return extracted;
      }
    }

    if (cleanTitle.isNotEmpty) return cleanTitle;
    return source == 'google_wallet' ? 'Pago Google Wallet' : 'Consumo Bancario';
  }

  static AccountModel? _matchAccount({
    required List<AccountModel> accounts,
    required String? cardLast4,
    required String fullText,
    required bool isWallet,
  }) {
    if (accounts.isEmpty) return null;

    // 1. Exact match by last 4 digits
    if (cardLast4 != null && cardLast4.isNotEmpty) {
      for (final acc in accounts) {
        if (acc.cardLast4Digits.trim() == cardLast4) {
          return acc;
        }
      }
    }

    // 2. Match by account name words
    final lowerText = fullText.toLowerCase();
    for (final acc in accounts) {
      final accNameLower = acc.name.trim().toLowerCase();
      if (accNameLower.length >= 3 && lowerText.contains(accNameLower)) {
        return acc;
      }
    }

    // 3. If text mentions "tarjeta credito" or is Google Wallet, prefer default credit card or first credit card
    if (isWallet ||
        lowerText.contains('tarjeta credito') ||
        lowerText.contains('tarjeta crédito') ||
        lowerText.contains('t.c.')) {
      for (final acc in accounts) {
        if (acc.isDefault && acc.type == AccountType.credit) return acc;
      }
      for (final acc in accounts) {
        if (acc.type == AccountType.credit) return acc;
      }
    }

    // 4. Fallback to default account
    for (final acc in accounts) {
      if (acc.isDefault) return acc;
    }
    return accounts.first;
  }

  static (String, String, String) _inferCategoryAndSubcategory({
    required String text,
    required List<CategoryModel> expenseCategories,
  }) {
    final lower = text.toLowerCase();

    (String, String, String)? resolve(String catId, String preferredSub) {
      for (final c in expenseCategories) {
        if (c.id == catId) {
          final sub = c.subcategories.firstWhere(
            (s) => s.toLowerCase() == preferredSub.toLowerCase(),
            orElse: () => c.subcategories.isNotEmpty
                ? c.subcategories.first
                : preferredSub,
          );
          return (c.id, c.name, sub);
        }
      }
      return null;
    }

    // Videojuegos (Steam, PlayStation, Xbox, Nintendo, etc.)
    if (_containsAny(lower, const [
      'steamgames',
      'steam ',
      'steampowered',
      'playstation',
      'xbox',
      'nintendo',
      'epic games',
      'riot games',
      'blizzard',
      'roblox',
      'videojuego',
    ])) {
      final r = resolve('cat_entretenimiento', 'Videojuegos');
      if (r != null) return r;
    }

    // Gasolina
    if (_containsAny(lower, const [
      'shell',
      'texaco',
      'puma',
      'gasolinera',
      'gasolina',
      'combustible',
      'uno ',
      'don arturo',
      'pacific oil',
    ])) {
      final r = resolve('cat_transporte', 'Gasolina');
      if (r != null) return r;
    }

    // Uber / Transporte
    if (_containsAny(lower, const ['uber', 'didi', 'indrive', 'taxi'])) {
      if (lower.contains('uber eats') || lower.contains('pedidosya')) {
        final r = resolve('cat_alimentacion', 'Comida a domicilio');
        if (r != null) return r;
      }
      final r = resolve('cat_transporte', 'Uber');
      if (r != null) return r;
    }
    if (_containsAny(lower, const ['parqueo', 'estacionamiento'])) {
      final r = resolve('cat_transporte', 'Estacionamiento');
      if (r != null) return r;
    }

    // Alimentación
    if (_containsAny(lower, const [
      'supermercado',
      'la torre',
      'paiz',
      'walmart',
      'pricesmart',
      'maxi despensa',
      'despensa familiar',
    ])) {
      final r = resolve('cat_alimentacion', 'Supermercado');
      if (r != null) return r;
    }
    if (_containsAny(lower, const [
      'pedidosya',
      'uber eats',
      'domicilio',
      'glovo',
    ])) {
      final r = resolve('cat_alimentacion', 'Comida a domicilio');
      if (r != null) return r;
    }
    if (_containsAny(lower, const [
      'starbucks',
      'barista',
      'cafe',
      'café',
      ' & cafe',
      '& café',
    ])) {
      final r = resolve('cat_alimentacion', 'Café');
      if (r != null) return r;
    }
    if (_containsAny(lower, const [
      'mcdonald',
      'burger king',
      'wendy',
      'kfc',
      'campero',
      'pizza',
      'taco bell',
      'subway',
      'little caesars',
      'comida rapida',
    ])) {
      final r = resolve('cat_alimentacion', 'Comida rápida');
      if (r != null) return r;
    }
    if (_containsAny(lower, const [
      'panaderia',
      'panadería',
      'san martin',
      'san martín',
      'patsy',
    ])) {
      final r = resolve('cat_alimentacion', 'Panadería');
      if (r != null) return r;
    }
    if (_containsAny(lower, const [
      'restaurante',
      'cebollines',
      'tre fratelli',
      'comedor',
      'comida',
      'almuerzo',
      'cena',
    ])) {
      final r = resolve('cat_alimentacion', 'Restaurantes');
      if (r != null) return r;
    }

    // Servicios & Entretenimiento
    if (_containsAny(lower, const ['spotify'])) {
      final r = resolve('cat_entretenimiento', 'Spotify');
      if (r != null) return r;
    }
    if (_containsAny(lower, const ['cine', 'cinemark', 'cinepolis'])) {
      final r = resolve('cat_entretenimiento', 'Cine');
      if (r != null) return r;
    }
    if (_containsAny(lower, const [
      'netflix',
      'disney',
      'hbo',
      'max.com',
      'prime video',
      'youtube',
      'apple.com/bill',
      'google *',
    ])) {
      final r = resolve('cat_servicios', 'Streaming');
      if (r != null) return r;
    }
    if (_containsAny(lower, const ['claro', 'tigo'])) {
      final r = resolve('cat_servicios', 'Teléfono');
      if (r != null) return r;
    }
    if (_containsAny(lower, const ['eegsa', 'energuate', 'electricidad'])) {
      final r = resolve('cat_servicios', 'Electricidad');
      if (r != null) return r;
    }

    // Salud
    if (_containsAny(lower, const [
      'farmacia',
      'galeno',
      'cruz verde',
      'meyko',
      'batres',
    ])) {
      final r = resolve('cat_salud', 'Farmacia');
      if (r != null) return r;
    }
    if (_containsAny(lower, const ['gimnasio', 'smart fit', 'impulso', 'gym'])) {
      final r = resolve('cat_salud', 'Gimnasio');
      if (r != null) return r;
    }

    // Fallback
    if (expenseCategories.isNotEmpty) {
      final fallbackCat = expenseCategories.firstWhere(
        (c) => c.id == 'cat_compras',
        orElse: () => expenseCategories.first,
      );
      final fallbackSub = fallbackCat.subcategories.isNotEmpty
          ? fallbackCat.subcategories.first
          : 'General';
      return (fallbackCat.id, fallbackCat.name, fallbackSub);
    }

    return ('cat_compras', 'Compras', 'General');
  }

  static bool _containsAny(String text, List<String> keywords) {
    for (final k in keywords) {
      if (text.contains(k)) return true;
    }
    return false;
  }
}

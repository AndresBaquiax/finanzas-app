class UserSettingsModel {
  final String userName;
  final String userEmail;
  final String? pinCode;
  final bool isSessionLocked;
  final String primaryCurrency; // 'GTQ', 'USD', 'EUR', 'MXN'
  final String language; // 'es', 'en'
  final bool isDarkMode;
  final double usdToGtqRate;
  final bool autoRegisterDetectedPayments;
  final bool walletDetectorEnabled;
  final bool smsDetectorEnabled;
  final String periodMode; // 'calendar_month', 'cutoff_cycle', 'custom_range'
  final int financialCutoffDay; // 1..31
  final DateTime? customPeriodStart;
  final DateTime? customPeriodEnd;

  const UserSettingsModel({
    this.userName = 'Usuario Principal',
    this.userEmail = 'usuario@finanzas.local',
    this.pinCode,
    this.isSessionLocked = false,
    this.primaryCurrency = 'GTQ',
    this.language = 'es',
    this.isDarkMode = false,
    this.usdToGtqRate = 7.75,
    this.autoRegisterDetectedPayments = true,
    this.walletDetectorEnabled = true,
    this.smsDetectorEnabled = true,
    this.periodMode = 'calendar_month',
    this.financialCutoffDay = 15,
    this.customPeriodStart,
    this.customPeriodEnd,
  });

  UserSettingsModel copyWith({
    String? userName,
    String? userEmail,
    String? pinCode,
    bool clearPin = false,
    bool? isSessionLocked,
    String? primaryCurrency,
    String? language,
    bool? isDarkMode,
    double? usdToGtqRate,
    bool? autoRegisterDetectedPayments,
    bool? walletDetectorEnabled,
    bool? smsDetectorEnabled,
    String? periodMode,
    int? financialCutoffDay,
    DateTime? customPeriodStart,
    DateTime? customPeriodEnd,
    bool clearCustomPeriod = false,
  }) {
    return UserSettingsModel(
      userName: userName ?? this.userName,
      userEmail: userEmail ?? this.userEmail,
      pinCode: clearPin ? null : (pinCode ?? this.pinCode),
      isSessionLocked: isSessionLocked ?? this.isSessionLocked,
      primaryCurrency: primaryCurrency ?? this.primaryCurrency,
      language: language ?? this.language,
      isDarkMode: isDarkMode ?? this.isDarkMode,
      usdToGtqRate: usdToGtqRate ?? this.usdToGtqRate,
      autoRegisterDetectedPayments:
          autoRegisterDetectedPayments ?? this.autoRegisterDetectedPayments,
      walletDetectorEnabled:
          walletDetectorEnabled ?? this.walletDetectorEnabled,
      smsDetectorEnabled: smsDetectorEnabled ?? this.smsDetectorEnabled,
      periodMode: periodMode ?? this.periodMode,
      financialCutoffDay: financialCutoffDay ?? this.financialCutoffDay,
      customPeriodStart: clearCustomPeriod
          ? null
          : (customPeriodStart ?? this.customPeriodStart),
      customPeriodEnd: clearCustomPeriod
          ? null
          : (customPeriodEnd ?? this.customPeriodEnd),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'userName': userName,
      'userEmail': userEmail,
      'pinCode': pinCode,
      'isSessionLocked': isSessionLocked,
      'primaryCurrency': primaryCurrency,
      'language': language,
      'isDarkMode': isDarkMode,
      'usdToGtqRate': usdToGtqRate,
      'autoRegisterDetectedPayments': autoRegisterDetectedPayments,
      'walletDetectorEnabled': walletDetectorEnabled,
      'smsDetectorEnabled': smsDetectorEnabled,
      'periodMode': periodMode,
      'financialCutoffDay': financialCutoffDay,
      'customPeriodStart': customPeriodStart?.toIso8601String(),
      'customPeriodEnd': customPeriodEnd?.toIso8601String(),
    };
  }

  factory UserSettingsModel.fromJson(Map<String, dynamic> json) {
    return UserSettingsModel(
      userName: (json['userName'] as String?) ?? 'Usuario Principal',
      userEmail: (json['userEmail'] as String?) ?? 'usuario@finanzas.local',
      pinCode: json['pinCode'] as String?,
      isSessionLocked: (json['isSessionLocked'] as bool?) ?? false,
      primaryCurrency: (json['primaryCurrency'] as String?) ?? 'GTQ',
      language: (json['language'] as String?) ?? 'es',
      isDarkMode: (json['isDarkMode'] as bool?) ?? false,
      usdToGtqRate: (json['usdToGtqRate'] as num?)?.toDouble() ?? 7.75,
      autoRegisterDetectedPayments:
          (json['autoRegisterDetectedPayments'] as bool?) ?? true,
      walletDetectorEnabled:
          (json['walletDetectorEnabled'] as bool?) ?? true,
      smsDetectorEnabled: (json['smsDetectorEnabled'] as bool?) ?? true,
      periodMode: (json['periodMode'] as String?) ?? 'calendar_month',
      financialCutoffDay: (json['financialCutoffDay'] as int?) ?? 15,
      customPeriodStart: json['customPeriodStart'] != null
          ? DateTime.tryParse(json['customPeriodStart'] as String)
          : null,
      customPeriodEnd: json['customPeriodEnd'] != null
          ? DateTime.tryParse(json['customPeriodEnd'] as String)
          : null,
    );
  }
}

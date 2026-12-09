/// Pro packages: hours, people, quality, prices and the legal text.
class PlanCatalog {
  PlanCatalog._();

  static const String termsVersion = '2026-12-08-v1';
  static const List<int> qualities = [240, 360, 480, 720];
  static const List<int> hoursOptions = [4, 10];
  static const List<int> peopleOptions = [10, 20, 30];

  // Monthly price in USD: _price[quality][hours][people]. Yearly = 10x monthly.
  static const Map<int, Map<int, Map<int, int>>> _price = {
    240: {4: {10: 3, 20: 5, 30: 8}, 10: {10: 7, 20: 13, 30: 19}},
    360: {4: {10: 5, 20: 9, 30: 13}, 10: {10: 11, 20: 21, 30: 31}},
    480: {4: {10: 8, 20: 15, 30: 21}, 10: {10: 18, 20: 34, 30: 51}},
    720: {4: {10: 15, 20: 27, 30: 39}, 10: {10: 33, 20: 63, 30: 93}},
  };

  static int monthlyPrice(int q, int h, int p) => _price[q]![h]![p]!;
  static int yearlyPrice(int q, int h, int p) => monthlyPrice(q, h, p) * 10;

  /// Google Play subscription id. Base plans: "monthly" and "yearly".
  static String productId(int h, int p, int q) => 'pro_h${h}_p${p}_q$q';

  static int maxHoursPerDay(int h) => h == 4 ? 1 : 2;
  static String perWeek(int h) => h == 4 ? '1 h' : '2.5 h';

  /// Shown before the price table. English on purpose: the app translates it.
  static const List<String> terms = [
    'Refund Policy (Pro Packages)',
    'When your purchase is completed, Lernova commits to making the purchased hours available to you for the entire package period (for example, one month). From that moment, the cost of these hours is reserved and paid to our infrastructure providers (live video and communication services), and it cannot be returned after payment.',
    'For this reason, purchases are non-refundable. This applies even if you do not use your hours during the package period, because your capacity is set aside for you until the period ends.',
    'Exceptions: if a technical problem on our side prevents you from using your hours, contact support and we will compensate you with hours or a refund. Refund rights set by the law where you live, or by Google Play\'s policies, are not affected by this policy.',
    'Purchase rules',
    'Your package gives you the hours, the maximum number of people (not counting the teacher) and the maximum video quality shown in the table. Video quality is adaptive and may drop below the maximum on slow connections.',
    'Hours are counted per monthly period; unused hours expire at the end of each period. Each package also has a daily limit: 1 hour per day for 4-hour packages and 2 hours per day for 10-hour packages.',
    'When your hours or your daily limit run out, the room is closed after a warning. Subscriptions renew automatically through Google Play until you cancel them in Google Play.',
  ];
}

import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import '../screens/online/pro_purchase_screen.dart';
import 'plan_catalog.dart';

const String kApiBase = 'https://lernova-token.vercel.app/api';

class NoHoursException implements Exception {
  final String message;
  NoHoursException(this.message);
  @override
  String toString() => message;
}

class PlanAvailability {
  final bool known;
  final double availableUsd;
  final double ratio;
  PlanAvailability(this.known, this.availableUsd, this.ratio);

  /// A new plan is sold only if its reserved service cost is covered.
  bool allows(int q, int h, int p, bool yearly) {
    final commit = PlanCatalog.monthlyPrice(q, h, p) * ratio * (yearly ? 12 : 1);
    return known && availableUsd >= commit;
  }
}

class MyPlan {
  final String id;
  final String status;
  final String period;
  final int hours;
  final int people;
  final int quality;
  final int usedSeconds;
  final int expiresAtMs;
  MyPlan(this.id, this.status, this.period, this.hours, this.people, this.quality,
      this.usedSeconds, this.expiresAtMs);

  factory MyPlan.from(String id, Map<String, dynamic> d) => MyPlan(
        id,
        (d['status'] ?? '') as String,
        (d['period'] ?? '') as String,
        (d['hours'] as num?)?.toInt() ?? 0,
        (d['people'] as num?)?.toInt() ?? 0,
        (d['quality'] as num?)?.toInt() ?? 360,
        (d['usedSeconds'] as num?)?.toInt() ?? 0,
        (d['expiresAtMs'] as num?)?.toInt() ?? 0,
      );

  double get hoursLeft => ((hours * 3600 - usedSeconds).clamp(0, 1 << 30)) / 3600.0;
  bool get isTrial => period == 'trial';
  String get label =>
      '${isTrial ? 'Free trial' : '$hours h'} · $people people · ${quality}p — ${hoursLeft.toStringAsFixed(1)} h left';
}

class PlanService {
  PlanService._();

  static final InAppPurchase _iap = InAppPurchase.instance;
  static StreamSubscription<List<PurchaseDetails>>? _sub;
  static void Function(String)? _onMsg;

  static void _say(String m) => _onMsg?.call(m);

  static Future<Map<String, String>> _headers() async {
    final t = await FirebaseAuth.instance.currentUser?.getIdToken();
    if (t == null) throw StateError('Not signed in');
    return {'Authorization': 'Bearer $t', 'Content-Type': 'application/json'};
  }

  // ---- store -------------------------------------------------------------

  static void start(void Function(String) onMsg) {
    _onMsg = onMsg;
    _sub?.cancel();
    _sub = _iap.purchaseStream.listen(_onPurchases, onError: (_) => _say('Store error. Please try again.'));
  }

  static void stop() {
    _sub?.cancel();
    _sub = null;
    _onMsg = null;
  }

  static Future<void> restore() => _iap.restorePurchases();

  static Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.status == PurchaseStatus.purchased || p.status == PurchaseStatus.restored) {
        final ok = await _verify(p);
        if (ok) {
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
          _say('Your plan is active.');
        } else {
          _say('Could not confirm the purchase yet. Keep the app open and tap "Restore purchases".');
        }
      } else if (p.status == PurchaseStatus.error) {
        _say(p.error?.message ?? 'Purchase failed.');
        if (p.pendingCompletePurchase) await _iap.completePurchase(p);
      } else if (p.status == PurchaseStatus.canceled) {
        _say('Purchase canceled.');
      }
    }
  }

  static Future<bool> _verify(PurchaseDetails p) async {
    try {
      final res = await http
          .post(Uri.parse('$kApiBase/verify'),
              headers: await _headers(),
              body: jsonEncode({
                'productId': p.productID,
                'purchaseToken': p.verificationData.serverVerificationData,
              }))
          .timeout(const Duration(seconds: 30));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Keys look like "pro_h4_p10_q360|monthly".
  static Future<Map<String, ProductDetails>> loadProducts() async {
    if (!await _iap.isAvailable()) return {};
    final ids = <String>{
      for (final q in PlanCatalog.qualities)
        for (final h in PlanCatalog.hoursOptions)
          for (final p in PlanCatalog.peopleOptions) PlanCatalog.productId(h, p, q),
    };
    final r = await _iap.queryProductDetails(ids);
    final out = <String, ProductDetails>{};
    for (final pd in r.productDetails) {
      if (pd is GooglePlayProductDetails) {
        final offers = pd.productDetails.subscriptionOfferDetails;
        final i = pd.subscriptionIndex;
        if (offers != null && i != null && i < offers.length && offers[i].offerId == null) {
          out['${pd.id}|${offers[i].basePlanId}'] = pd;
        }
      }
    }
    return out;
  }

  static Future<void> buy(ProductDetails pd) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final param = GooglePlayPurchaseParam(productDetails: pd, applicationUserName: uid);
    await _iap.buyNonConsumable(purchaseParam: param);
  }

  // ---- server ------------------------------------------------------------

  static Future<PlanAvailability> availability() async {
    final res = await http
        .get(Uri.parse('$kApiBase/plans'), headers: await _headers())
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return PlanAvailability(false, 0, 0.7);
    final d = jsonDecode(res.body) as Map<String, dynamic>;
    return PlanAvailability(
      d['known'] == true,
      (d['availableUsd'] as num?)?.toDouble() ?? 0,
      (d['ratio'] as num?)?.toDouble() ?? 0.7,
    );
  }

  static Future<void> acceptTerms() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Not signed in');
    await FirebaseFirestore.instance.collection('termsAcceptances').doc(uid).set({
      'version': PlanCatalog.termsVersion,
      'acceptedAt': FieldValue.serverTimestamp(),
      'locale': WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag(),
    });
  }

  static Stream<List<MyPlan>> myPlans() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Stream<List<MyPlan>>.empty();
    return FirebaseFirestore.instance
        .collection('entitlements')
        .where('uid', isEqualTo: uid)
        .snapshots()
        .map((s) => s.docs
            .map((d) => MyPlan.from(d.id, d.data()))
            .where((p) => p.status == 'active')
            .toList());
  }

  /// Chooses which plan a new teaching room uses ("trial" = the free hour).
  /// Opens the purchase page and throws [NoHoursException] when nothing is left.
  static Future<String> pickEntitlementId(BuildContext context) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw NoHoursException('Please sign in first.');
    final snap = await FirebaseFirestore.instance
        .collection('entitlements')
        .where('uid', isEqualTo: uid)
        .get();
    final now = DateTime.now().millisecondsSinceEpoch;
    final choices = <String, String>{};
    var trialUsed = false;
    for (final d in snap.docs) {
      final p = MyPlan.from(d.id, d.data());
      if (p.status != 'active') continue;
      if (p.isTrial) {
        trialUsed = p.hoursLeft <= 0;
        continue;
      }
      if (p.expiresAtMs < now - 2 * 24 * 3600 * 1000) continue;
      if (p.hoursLeft <= 0) continue;
      choices[p.id] = p.label;
    }
    final trialExists = snap.docs.any((d) => d.id == 'trial_$uid');
    if (!trialExists || !trialUsed) {
      choices['trial'] = 'Free trial · 1 h · 10 people · 360p';
    }
    if (choices.isEmpty) {
      Future.microtask(() => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ProPurchaseScreen())));
      throw NoHoursException('No hours left. Choose a Pro package to continue.');
    }
    if (choices.length == 1) return choices.keys.first;
    final picked = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Choose a plan for this room'),
        children: [
          for (final e in choices.entries)
            SimpleDialogOption(onPressed: () => Navigator.pop(c, e.key), child: Text(e.value)),
        ],
      ),
    );
    if (picked == null) throw NoHoursException('No plan was chosen.');
    return picked;
  }
}

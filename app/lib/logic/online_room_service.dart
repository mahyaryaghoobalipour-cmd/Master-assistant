import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../models/role_type.dart';
import 'locale_service.dart';

class OnlineRoomService {
  OnlineRoomService._();

  static final _rooms = FirebaseFirestore.instance.collection('rooms');

  static const int minPlayers = 3;
  static const int maxPlayers = 12;
  static const int minTurnSeconds = 15;
  static const int maxTurnSeconds = 180;
  static const int challengeWindowSeconds = 10;

  static String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  static Future<String> createRoom({
    required bool isPrivate,
    required bool withVideo,
  }) async {
    final uid = _uid;
    if (uid == null) {
      throw StateError('Must be signed in to create an online room.');
    }

    for (var attempt = 0; attempt < 5; attempt++) {
      final code = _generateRoomCode();
      final ref = _rooms.doc(code);

      final created =
          await FirebaseFirestore.instance.runTransaction((tx) async {
        final existing = await tx.get(ref);
        if (existing.exists) return false;

        tx.set(ref, {
          'roomCode': code,
          'hostUid': uid,
          'status': 'lobby',
          'playerUids': [uid],
          'isPrivate': isPrivate,
          'withVideo': withVideo,
          'removedUids': <String>[],
          'votingRound': 'none',
          'votingIndex': -1,
          'votes': <String, dynamic>{},
          'defenseCandidates': <String>[],
          'turnDurationSeconds': 60,
          'speakingIndex': -1,
          'speakingPhase': 'none',
          'speakingPhaseStartedAt': null,
          'speakingChallengeRequests': <String>[],
          'speakingGrantedChallengerUid': null,
          'speakingUsedOnce': <String>[],
          'speakingDone': <String>[],
          'speakingHadOfficialTurn': <String>[],
          'speakingRoundLocked': false,
          'speakingLikes': <String, dynamic>{},
          'speakingDislikes': <String, dynamic>{},
          'rolesAssigned': false,
          'roomKind': 'mafia',
          'speakingQueue': <String>[],
          'activeSlots': List<String?>.filled(maxPlayers, null),
          'speakingPermissionUid': null,
          'language': LocaleService.instance.languageCode.value,
          'createdAt': FieldValue.serverTimestamp(),
          'expiresAt': Timestamp.fromDate(
            DateTime.now().toUtc().add(const Duration(hours: 6)),
          ),
        });

        return true;
      });

      if (created) return code;
    }

    throw StateError('Could not allocate a room code, please try again.');
  }

  static Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
      listPublicRooms() async {
    final snapshot = await _rooms
        .where('status', isEqualTo: 'lobby')
        .where('isPrivate', isEqualTo: false)
        .where(
          'language',
          isEqualTo: LocaleService.instance.languageCode.value,
        )
        .limit(20)
        .get();

    return snapshot.docs;
  }

  static Future<void> joinRoom(String code) async {
    final uid = _uid;

    if (uid == null) {
      throw StateError('Must be signed in to join an online room.');
    }

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);

      if (!snap.exists) {
        throw StateError('Room not found.');
      }

      final data = snap.data()!;

      if (data['status'] != 'lobby') {
        throw StateError('This game has already started.');
      }

      final players = List<String>.from(data['playerUids'] as List);

      if (players.contains(uid)) return;

      final roomKind = data['roomKind'] as String? ?? 'mafia';

      if (roomKind != 'teaching' && players.length >= maxPlayers) {
        throw StateError('Room is full.');
      }

      tx.update(ref, {
        'playerUids': FieldValue.arrayUnion([uid]),
      });
    });
  }

  static Future<void> leaveRoom(String code) async {
    final uid = _uid;
    if (uid == null) return;

    await _rooms.doc(code).update({
      'playerUids': FieldValue.arrayRemove([uid]),
    });
  }

  static Stream<DocumentSnapshot<Map<String, dynamic>>> watchRoom(
    String code,
  ) {
    return _rooms.doc(code).snapshots();
  }

  static Future<void> startVoting(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != uid) return;

      final players = List<String>.from(data['playerUids'] as List);
      final removed =
          List<String>.from(data['removedUids'] as List? ?? []);

      final firstIndex =
          players.indexWhere((p) => !removed.contains(p));

      if (firstIndex == -1) return;

      tx.update(ref, {
        'votingRound': 'first',
        'votingIndex': firstIndex,
        'votes': <String, dynamic>{},
        'defenseCandidates': <String>[],
      });
    });
  }

  static Future<void> castVote(
    String code,
    String targetUid,
  ) async {
    final uid = _uid;
    if (uid == null || uid == targetUid) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;
      final players = List<String>.from(data['playerUids'] as List);
      final votingIndex = data['votingIndex'] as int? ?? -1;

      if (votingIndex < 0 || votingIndex >= players.length) return;
      if (players[votingIndex] != targetUid) return;

      final votes =
          Map<String, dynamic>.from(data['votes'] as Map? ?? {});

      final current =
          List<String>.from(votes[targetUid] as List? ?? []);

      if (current.contains(uid)) return;

      current.add(uid);
      votes[targetUid] = current;

      tx.update(ref, {'votes': votes});
    });
  }

  static Future<void> advanceVoting(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != uid) return;

      final players = List<String>.from(data['playerUids'] as List);
      final removed =
          List<String>.from(data['removedUids'] as List? ?? []);

      final votingIndex = data['votingIndex'] as int? ?? -1;

      if (votingIndex < 0 || votingIndex >= players.length) return;

      final target = players[votingIndex];

      final votes =
          Map<String, dynamic>.from(data['votes'] as Map? ?? {});

      final voteCount =
          (votes[target] as List? ?? []).length;

      final activeCount = players.length - removed.length;
      final majority = ((activeCount - 1) ~/ 2) + 1;

      final defenseCandidates =
          List<String>.from(
        data['defenseCandidates'] as List? ?? [],
      );

      if (voteCount >= majority &&
          !defenseCandidates.contains(target)) {
        defenseCandidates.add(target);
      }

      var nextIndex = -1;

      for (var i = votingIndex + 1; i < players.length; i++) {
        if (!removed.contains(players[i])) {
          nextIndex = i;
          break;
        }
      }

      if (nextIndex == -1) {
        tx.update(ref, {
          'votingRound': 'defense',
          'votingIndex': -1,
          'defenseCandidates': defenseCandidates,
        });
      } else {
        tx.update(ref, {
          'votingIndex': nextIndex,
          'defenseCandidates': defenseCandidates,
        });
      }
    });
  }

  static Future<void> startSpeaking(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != uid) return;

      final players = List<String>.from(data['playerUids'] as List);
      final removed =
          List<String>.from(data['removedUids'] as List? ?? []);

      final firstIndex =
          players.indexWhere((p) => !removed.contains(p));

      if (firstIndex == -1) return;

      tx.update(ref, {
        'speakingIndex': firstIndex,
        'speakingPhase': 'challenge_window',
        'speakingPhaseStartedAt':
            FieldValue.serverTimestamp(),
        'speakingChallengeRequests': <String>[],
        'speakingGrantedChallengerUid': null,
        'speakingLikes': <String, dynamic>{},
        'speakingDislikes': <String, dynamic>{},
        'speakingRoundLocked': false,
      });
    });
  }

  static Future<void> adjustTurnDuration(
    String code,
    int deltaSeconds,
  ) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != uid) return;

      final current =
          data['turnDurationSeconds'] as int? ?? 60;

      final next =
          (current + deltaSeconds)
              .clamp(minTurnSeconds, maxTurnSeconds);

      tx.update(ref, {
        'turnDurationSeconds': next,
      });
    });
  }

  static Future<void> requestChallenge(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['speakingPhase'] != 'challenge_window') return;

      final players = List<String>.from(data['playerUids'] as List);
      final speakingIndex =
          data['speakingIndex'] as int? ?? -1;

      if (speakingIndex < 0 ||
          speakingIndex >= players.length) {
        return;
      }

      if (players[speakingIndex] == uid) return;

      final requests =
          List<String>.from(
        data['speakingChallengeRequests'] as List? ?? [],
      );

      if (requests.contains(uid)) return;

      requests.add(uid);

      tx.update(ref, {
        'speakingChallengeRequests': requests,
      });
    });
  }

  static Future<void> grantChallenge(
    String code,
    String challengerUid,
  ) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['speakingPhase'] != 'challenge_window') return;

      final players =
          List<String>.from(data['playerUids'] as List);

      final speakingIndex =
          data['speakingIndex'] as int? ?? -1;

      if (speakingIndex < 0 ||
          speakingIndex >= players.length) {
        return;
      }

      if (players[speakingIndex] != uid) return;

      final requests =
          List<String>.from(
        data['speakingChallengeRequests'] as List? ?? [],
      );

      if (!requests.contains(challengerUid)) return;

      tx.update(ref, {
        'speakingGrantedChallengerUid': challengerUid,
      });
    });
  }

  static Future<void> beginOfficialTurn(String code) async {
    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['speakingPhase'] != 'challenge_window') return;

      tx.update(ref, {
        'speakingPhase': 'speaking',
        'speakingPhaseStartedAt':
            FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> finishSpeakingTurn(String code) async {
    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      final phase = data['speakingPhase'] as String?;

      if (phase != 'speaking' &&
          phase != 'challenger_speaking') {
        return;
      }

      final players =
          List<String>.from(data['playerUids'] as List);

      final removed =
          List<String>.from(
        data['removedUids'] as List? ?? [],
      );

      final speakingIndex =
          data['speakingIndex'] as int? ?? -1;

      if (speakingIndex < 0 ||
          speakingIndex >= players.length) {
        return;
      }

      final officialSeat = players[speakingIndex];

      final grantedChallenger =
          data['speakingGrantedChallengerUid'] as String?;

      final finishedUid =
          phase == 'speaking'
              ? officialSeat
              : grantedChallenger;

      if (finishedUid == null) return;

      final usedOnce =
          List<String>.from(
        data['speakingUsedOnce'] as List? ?? [],
      );

      final done =
          List<String>.from(
        data['speakingDone'] as List? ?? [],
      );

      if (usedOnce.contains(finishedUid)) {
        usedOnce.remove(finishedUid);
        if (!done.contains(finishedUid)) {
          done.add(finishedUid);
        }
      } else {
        usedOnce.add(finishedUid);
      }

      final hadOfficialTurn =
          List<String>.from(
        data['speakingHadOfficialTurn'] as List? ?? [],
      );

      if (phase == 'speaking') {
        hadOfficialTurn.add(officialSeat);
      }

      if (phase == 'speaking' &&
          grantedChallenger != null) {
        tx.update(ref, {
          'speakingPhase': 'challenger_speaking',
          'speakingPhaseStartedAt':
              FieldValue.serverTimestamp(),
          'speakingUsedOnce': usedOnce,
          'speakingDone': done,
          'speakingHadOfficialTurn': hadOfficialTurn,
        });
        return;
      }

      var nextIndex = -1;

      for (var i = speakingIndex + 1;
          i < players.length;
          i++) {
        if (!removed.contains(players[i])) {
          nextIndex = i;
          break;
        }
      }

      if (nextIndex == -1) {
        tx.update(ref, {
          'speakingPhase': 'none',
          'speakingRoundLocked': true,
          'speakingGrantedChallengerUid': null,
          'speakingChallengeRequests': <String>[],
          'speakingUsedOnce': usedOnce,
          'speakingDone': done,
          'speakingHadOfficialTurn': hadOfficialTurn,
        });
      } else {
        tx.update(ref, {
          'speakingIndex': nextIndex,
          'speakingPhase': 'challenge_window',
          'speakingPhaseStartedAt':
              FieldValue.serverTimestamp(),
          'speakingGrantedChallengerUid': null,
          'speakingChallengeRequests': <String>[],
          'speakingLikes': <String, dynamic>{},
          'speakingDislikes': <String, dynamic>{},
          'speakingUsedOnce': usedOnce,
          'speakingDone': done,
          'speakingHadOfficialTurn': hadOfficialTurn,
        });
      }
    });
  }

  static String? currentSpeakerUid(
    Map<String, dynamic> data,
  ) {
    final players =
        List<String>.from(
      data['playerUids'] as List? ?? [],
    );

    final speakingIndex =
        data['speakingIndex'] as int? ?? -1;

    if (speakingIndex < 0 ||
        speakingIndex >= players.length) {
      return null;
    }

    final phase = data['speakingPhase'] as String?;

    if (phase == 'challenger_speaking') {
      return data['speakingGrantedChallengerUid']
          as String?;
    }

    return players[speakingIndex];
  }

  static Future<void> toggleLike(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      final target = currentSpeakerUid(data);

      if (target == null || target == uid) return;

      final likes =
          Map<String, dynamic>.from(
        data['speakingLikes'] as Map? ?? {},
      );

      final dislikes =
          Map<String, dynamic>.from(
        data['speakingDislikes'] as Map? ?? {},
      );

      final likeList =
          List<String>.from(
        likes[target] as List? ?? [],
      );

      final dislikeList =
          List<String>.from(
        dislikes[target] as List? ?? [],
      );

      if (likeList.contains(uid)) {
        likeList.remove(uid);
      } else {
        likeList.add(uid);
        dislikeList.remove(uid);
      }

      likes[target] = likeList;
      dislikes[target] = dislikeList;

      tx.update(ref, {
        'speakingLikes': likes,
        'speakingDislikes': dislikes,
      });
    });
  }

  static Future<void> toggleDislike(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      final target = currentSpeakerUid(data);

      if (target == null || target == uid) return;

      final likes =
          Map<String, dynamic>.from(
        data['speakingLikes'] as Map? ?? {},
      );

      final dislikes =
          Map<String, dynamic>.from(
        data['speakingDislikes'] as Map? ?? {},
      );

      final likeList =
          List<String>.from(
        likes[target] as List? ?? [],
      );

      final dislikeList =
          List<String>.from(
        dislikes[target] as List? ?? [],
      );

      if (dislikeList.contains(uid)) {
        dislikeList.remove(uid);
      } else {
        dislikeList.add(uid);
        likeList.remove(uid);
      }

      likes[target] = likeList;
      dislikes[target] = dislikeList;

      tx.update(ref, {
        'speakingLikes': likes,
        'speakingDislikes': dislikes,
      });
    });
  }

  static Future<void> cleanupExpiredRooms() async {
    if (_uid == null) return;

    try {
      final expired = await _rooms
          .where('expiresAt', isLessThan: Timestamp.now())
          .limit(5)
          .get();

      for (final doc in expired.docs) {
        await doc.reference.delete();
      }
    } catch (_) {}
  }

  /// The teacher chooses the picture quality (height in pixels) for the whole room.
  static const List<int> videoHeights = [144, 240, 360, 480, 720, 1080];

  static Future<void> setVideoQuality(String code, int height) async {
    final me = _uid;
    if (me == null || !videoHeights.contains(height)) return;
    final ref = _rooms.doc(code);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;
      if (snap.data()!['hostUid'] != me) return;
      tx.update(ref, {'videoHeight': height});
    });
  }

  /// The list of people who already spoke: the newest speaker is last.
  static List<String> _logWith(Map<String, dynamic> data, String uid) {
    final log = List<String>.from(data['spokeLog'] as List? ?? []);
    log.remove(uid);
    log.add(uid);
    return log;
  }

  /// Ends the current turn. The teacher can end any turn; a speaker can end
  /// his or her own. The speaker leaves the seat and moves to the end of the table.
  static Future<void> revokeSpeakingPermission(String code) async {
    final me = _uid;
    if (me == null) return;
    final ref = _rooms.doc(code);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;
      final data = snap.data()!;
      final floor = data['speakingPermissionUid'] as String?;
      if (floor == null) return;
      if (data['hostUid'] != me && floor != me) return;
      final slots = List<String?>.from(data['activeSlots'] as List? ?? []);
      final i = slots.indexOf(floor);
      if (i >= 0) slots[i] = null;
      tx.update(ref, {
        'speakingPermissionUid': null,
        'activeSlots': slots,
        'spokeLog': _logWith(data, floor),
      });
    });
  }

  /// Thumbs up for the person who has the floor. Tap again to take it back.
  static Future<void> likeSpeaker(String code) async {
    final uid = _uid;
    if (uid == null) return;
    final ref = _rooms.doc(code);
    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;
      final data = snap.data()!;
      final target = data['speakingPermissionUid'] as String?;
      if (target == null || target == uid) return;
      final likes = Map<String, dynamic>.from(data['speakingLikes'] as Map? ?? {});
      final list = List<String>.from(likes[target] as List? ?? []);
      if (list.contains(uid)) {
        list.remove(uid);
      } else {
        list.add(uid);
      }
      likes[target] = list;
      tx.update(ref, {'speakingLikes': likes});
    });
  }

  /// Puts your name and profile picture in the room so others see them in the table.
  /// If the room does not allow it, the table simply shows a letter instead.
  static Future<void> publishProfile(String code) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    var name = user.displayName ?? '';
    if (name.isEmpty) {
      final e = user.email ?? '';
      name = e.contains('@') ? e.split('@').first : '';
    }
    try {
      await _rooms.doc(code).update({
        'profiles.${user.uid}': {'n': name, 'p': user.photoURL ?? ''},
      });
    } catch (_) {}
  }

  static Future<void> likeRoom(String code) async {
    await _rooms.doc(code).update({'likeCount': FieldValue.increment(1)});
  }

  static Future<void> blockPlayer(String code, String uid) async {
    await _rooms.doc(code).update({'blockedUids': FieldValue.arrayUnion([uid])});
    await kickPlayer(code, uid);
  }

  static Future<void> unblockPlayer(String code, String uid) async {
    await _rooms.doc(code).update({
      'blockedUids': FieldValue.arrayRemove([uid]),
      'removedUids': FieldValue.arrayRemove([uid]),
    });
  }

  static Future<void> setRoomCancelled(String code, bool cancelled) async {
    await _rooms.doc(code).update({'cancelled': cancelled});
  }

  static Future<String> createTeachingRoom({
    String? entitlementId,
    required bool isPrivate,
    required bool withVideo,
    String roomName = '',
    DateTime? scheduledAt,
  }) async {
    final uid = _uid;

    if (uid == null) {
      throw StateError('Must be signed in to create a room.');
    }

    for (var attempt = 0; attempt < 5; attempt++) {
      final code = _generateRoomCode();
      final ref = _rooms.doc(code);

      final created =
          await FirebaseFirestore.instance.runTransaction((tx) async {
        final existing = await tx.get(ref);

        if (existing.exists) return false;

        tx.set(ref, {
          'roomCode': code,
          'hostUid': uid,
          'status': 'lobby',
          'playerUids': [uid],
          'isPrivate': isPrivate,
          'withVideo': withVideo,
          'removedUids': <String>[],
          'votingRound': 'none',
          'votingIndex': -1,
          'votes': <String, dynamic>{},
          'defenseCandidates': <String>[],
          'turnDurationSeconds': 60,
          'speakingIndex': -1,
          'speakingPhase': 'none',
          'speakingPhaseStartedAt': null,
          'speakingChallengeRequests': <String>[],
          'speakingGrantedChallengerUid': null,
          'speakingUsedOnce': <String>[],
          'speakingDone': <String>[],
          'speakingHadOfficialTurn': <String>[],
          'speakingRoundLocked': false,
          'speakingLikes': <String, dynamic>{},
          'speakingDislikes': <String, dynamic>{},
          'rolesAssigned': false,
          'roomKind': 'teaching',
          'roomName': roomName,
          'entitlementId': entitlementId,
          'scheduledAt': scheduledAt == null ? null : Timestamp.fromDate(scheduledAt.toUtc()),
          'cancelled': false,
          'speakingQueue': <String>[],
          'activeSlots': List<String?>.filled(maxPlayers, null),
          'speakingPermissionUid': null,
          'language': LocaleService.instance.languageCode.value,
          'createdAt': FieldValue.serverTimestamp(),
          'expiresAt': Timestamp.fromDate(
            (scheduledAt ?? DateTime.now()).toUtc().add(
              const Duration(hours: 6),
            ),
          ),
        });

        return true;
      });

      if (created) return code;
    }

    throw StateError(
      'Could not allocate a room code, please try again.',
    );
  }

  static Future<void> requestSpeakingTurn(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      final queue =
          List<String>.from(
        data['speakingQueue'] as List? ?? [],
      );

      final slots =
          List<String?>.from(
        data['activeSlots'] as List? ?? [],
      );

      if (queue.contains(uid) || slots.contains(uid)) return;

      queue.add(uid);

      tx.update(ref, {
        'speakingQueue': queue,
      });
    });
  }

  static Future<void> cancelSpeakingRequest(
    String code,
  ) async {
    final uid = _uid;
    if (uid == null) return;

    await _rooms.doc(code).update({
      'speakingQueue': FieldValue.arrayRemove([uid]),
    });
  }

  static Future<void> admitToSlot(
    String code,
    String uid,
    int slotIndex,
  ) async {
    final hostUid = _uid;
    if (hostUid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != hostUid) return;

      final slots =
          List<String?>.from(
        data['activeSlots'] as List? ?? [],
      );

      if (slotIndex < 0 ||
          slotIndex >= slots.length ||
          slots[slotIndex] != null) {
        return;
      }

      final queue =
          List<String>.from(
        data['speakingQueue'] as List? ?? [],
      );

      if (!queue.contains(uid)) return;

      queue.remove(uid);
      slots[slotIndex] = uid;

      tx.update(ref, {
        'speakingQueue': queue,
        'activeSlots': slots,
      });
    });
  }

  static Future<void> removeFromSlot(
    String code,
    int slotIndex,
  ) async {
    final hostUid = _uid;
    if (hostUid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != hostUid) return;

      final slots =
          List<String?>.from(
        data['activeSlots'] as List? ?? [],
      );

      if (slotIndex < 0 ||
          slotIndex >= slots.length) {
        return;
      }

      final removedUid = slots[slotIndex];

      slots[slotIndex] = null;

      final updates = <String, dynamic>{
        'activeSlots': slots,
      };

      if (removedUid != null &&
          data['speakingPermissionUid'] == removedUid) {
        updates['speakingPermissionUid'] = null;
        updates['spokeLog'] = _logWith(data, removedUid);
      }

      tx.update(ref, updates);
    });
  }

  static Future<void> grantSpeakingPermission(
    String code,
    String uid,
  ) async {
    final hostUid = _uid;
    if (hostUid == null) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != hostUid) return;

      final slots =
          List<String?>.from(
        data['activeSlots'] as List? ?? [],
      );

      if (!slots.contains(uid)) return;

      final updates = <String, dynamic>{'speakingPermissionUid': uid};
      final prev = data['speakingPermissionUid'] as String?;
      if (prev != null && prev != uid) {
        final pi = slots.indexOf(prev);
        if (pi >= 0) slots[pi] = null;
        updates['activeSlots'] = slots;
        updates['spokeLog'] = _logWith(data, prev);
      }
      tx.update(ref, updates);
    });
  }

  static Future<void> kickPlayer(
    String code,
    String targetUid,
  ) async {
    final hostUid = _uid;

    if (hostUid == null || hostUid == targetUid) return;

    final ref = _rooms.doc(code);

    await FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return;

      final data = snap.data()!;

      if (data['hostUid'] != hostUid) return;

      final players =
          List<String>.from(data['playerUids'] as List);

      if (!players.contains(targetUid)) return;

      players.remove(targetUid);

      final queue =
          List<String>.from(
        data['speakingQueue'] as List? ?? [],
      );

      queue.remove(targetUid);

      final slots =
          List<String?>.from(
        data['activeSlots'] as List? ?? [],
      );

      for (var i = 0; i < slots.length; i++) {
        if (slots[i] == targetUid) {
          slots[i] = null;
        }
      }

      final updates = <String, dynamic>{
        'playerUids': players,
        'speakingQueue': queue,
        'activeSlots': slots,
      };

      if (data['speakingPermissionUid'] == targetUid) {
        updates['speakingPermissionUid'] = null;
      }

      tx.update(ref, updates);
    });
  }

  static Future<void> assignRoles(String code) async {
    final uid = _uid;
    if (uid == null) return;

    final roomRef = _rooms.doc(code);
    final snap = await roomRef.get();

    if (!snap.exists) return;

    final data = snap.data()!;

    if (data['hostUid'] != uid) return;

    final players =
        List<String>.from(data['playerUids'] as List);

    final pool = _buildRolePool(players.length);

    final batch = FirebaseFirestore.instance.batch();

    for (var i = 0; i < players.length; i++) {
      batch.set(
        roomRef.collection('privateRoles').doc(players[i]),
        {'roleId': pool[i].name},
      );
    }

    batch.update(roomRef, {
      'rolesAssigned': true,
    });

    await batch.commit();
  }

  static Future<RoleType?> fetchMyRole(String code) async {
    final uid = _uid;
    if (uid == null) return null;

    final doc = await _rooms
        .doc(code)
        .collection('privateRoles')
        .doc(uid)
        .get();

    if (!doc.exists) return null;

    final roleId = doc.data()?['roleId'] as String?;

    if (roleId == null) return null;

    try {
      return RoleType.values.byName(roleId);
    } catch (_) {
      return null;
    }
  }

  static List<RoleType> _buildRolePool(int n) {
    final mafiaCount =
        (n / 3).round().clamp(1, n - 1);

    final roles = <RoleType>[
      RoleType.godfather,
    ];

    for (var i = 1; i < mafiaCount; i++) {
      roles.add(RoleType.mafia);
    }

    var remaining = n - roles.length;

    if (remaining > 0 && n >= 5) {
      roles.add(RoleType.detective);
      remaining--;
    }

    if (remaining > 0 && n >= 6) {
      roles.add(RoleType.sniper);
      remaining--;
    }

    if (remaining > 0 && n >= 7) {
      roles.add(RoleType.doctor);
      remaining--;
    }

    for (var i = 0; i < remaining; i++) {
      roles.add(RoleType.citizen);
    }

    roles.shuffle();

    return roles;
  }

  static String _generateRoomCode() {
    const chars =
        'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

    final rand = Random.secure();

    return List.generate(
      5,
      (_) => chars[rand.nextInt(chars.length)],
    ).join();
  }
}

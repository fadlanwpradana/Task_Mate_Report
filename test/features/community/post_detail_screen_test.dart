import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_mate_v4/core/app_scope.dart';
import 'package:task_mate_v4/core/services/locale_controller.dart';
import 'package:task_mate_v4/core/services/storage_service.dart';
import 'package:task_mate_v4/features/chat/services/local_chat_repository.dart';
import 'package:task_mate_v4/features/community/screens/post_detail_screen.dart';
import 'package:task_mate_v4/features/community/services/local_community_repository.dart';
import 'package:task_mate_v4/features/community/widgets/post_card.dart';
import 'package:task_mate_v4/features/community/widgets/post_image_gallery.dart';
import 'package:task_mate_v4/features/community/widgets/post_video_player.dart';
import 'package:task_mate_v4/features/intro/services/onboarding_controller.dart';
import 'package:task_mate_v4/features/profile/services/profile_settings.dart';
import 'package:task_mate_v4/features/tasks/services/task_repository.dart';
import 'package:task_mate_v4/features/tasks/services/task_store.dart';
import 'package:task_mate_v4/l10n/app_localizations.dart';
import 'package:task_mate_v4/models/post_model.dart';

class _Fixture {
  _Fixture(this.services, this.repository, this.postIds);

  final AppServices services;
  final LocalCommunityRepository repository;
  final List<String> postIds;

  void dispose() {
    services.tasks.dispose();
    services.profile.dispose();
    services.community.dispose();
    services.chat.dispose();
    services.locale.dispose();
    services.onboarding.dispose();
  }
}

Future<_Fixture> _fixture(Iterable<PostModel> posts) async {
  final storage = StorageService();
  final repository = LocalCommunityRepository(storage);
  final postList = posts.toList();
  for (final post in postList) {
    await repository.addPost(post, postId: post.id);
  }
  final services = AppServices(
    tasks: TaskRepository.withStore(EmptyTaskStore()),
    profile: ProfileSettings(storage),
    community: repository,
    chat: LocalChatRepository(storage),
    locale: LocaleController(storage),
    onboarding: OnboardingController(storage),
    currentUserId: LocalCommunityRepository.meId,
    online: false,
  )..currentUserName = 'Me';
  return _Fixture(
    services,
    repository,
    postList.map((post) => post.id).toList(),
  );
}

Widget _app(_Fixture fixture) => AppScope(
  services: fixture.services,
  child: MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: ListenableBuilder(
        listenable: fixture.repository,
        builder: (context, _) => ListView(
          children: [
            for (final id in fixture.postIds)
              if (fixture.repository.postById(id) case final post?)
                PostCard(key: ValueKey(post.id), post: post),
          ],
        ),
      ),
    ),
  ),
);

PostModel _post(
  String id, {
  String title = 'Detail title',
  String body = 'Complete post body',
  String? authorId,
  List<String> imageUrls = const [],
  PostMediaType? mediaType,
  String? videoUrl,
  int likeCount = 0,
}) => PostModel(
  id: id,
  authorId: authorId,
  authorName: 'Ari',
  type: PostType.discussion,
  title: title,
  body: body,
  imageUrls: imageUrls,
  mediaType: mediaType,
  videoUrl: videoUrl,
  likeCount: likeCount,
  createdAt: DateTime.utc(2026),
);

void main() {
  testWidgets('opens the tapped feed post and shows its complete details', (
    tester,
  ) async {
    final fixture = await _fixture([
      _post('first', title: 'First post'),
      _post(
        'selected',
        title: 'Selected post',
        body: 'The full selected post body appears here.',
      ),
    ]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(_app(fixture));

    await tester.tap(find.text('Selected post').first);
    await tester.pumpAndSettle();

    final detail = tester.widget<PostDetailScreen>(
      find.byType(PostDetailScreen),
    );
    expect(detail.postId, 'selected');
    expect(
      find.text('The full selected post body appears here.'),
      findsOneWidget,
    );
  });

  testWidgets('feed like interaction does not open the detail route', (
    tester,
  ) async {
    final fixture = await _fixture([_post('feed-like')]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(_app(fixture));

    await tester.tap(
      find
          .descendant(
            of: find.byType(PostActions).first,
            matching: find.byType(TextButton),
          )
          .first,
    );
    await tester.pumpAndSettle();

    expect(find.byType(PostDetailScreen), findsNothing);
    expect(fixture.repository.postById('feed-like')!.likeCount, 1);
  });

  testWidgets('detail gallery retains every image and opens fullscreen', (
    tester,
  ) async {
    final fixture = await _fixture([
      _post(
        'photos',
        imageUrls: const [
          'https://example.test/one.jpg',
          'https://example.test/two.jpg',
          'https://example.test/three.jpg',
        ],
      ),
    ]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(_app(fixture));

    await tester.tap(
      find
          .descendant(
            of: find.byType(PostImageGallery).first,
            matching: find.byType(Image),
          )
          .first,
    );
    await tester.pumpAndSettle();

    expect(find.byType(PostDetailScreen), findsOneWidget);
    final gallery = tester.widget<PostImageGallery>(
      find.byType(PostImageGallery).last,
    );
    expect(gallery.imageUrls, hasLength(3));
    expect(gallery.imageFit, BoxFit.contain);

    await tester.tap(
      find
          .descendant(
            of: find.byType(PostImageGallery).last,
            matching: find.byType(InkWell),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.text('1/3'), findsOneWidget);
  });

  testWidgets('video detail uses the existing video player and URL', (
    tester,
  ) async {
    const videoUrl = 'https://res.cloudinary.com/demo/video/upload/clip.mp4';
    final fixture = await _fixture([
      _post('video', mediaType: PostMediaType.video, videoUrl: videoUrl),
    ]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(_app(fixture));

    await tester.tap(find.text('Detail title').first);
    await tester.pump();

    final player = tester.widget<PostVideoPlayer>(
      find.byType(PostVideoPlayer).last,
    );
    expect(player.videoUrl, videoUrl);
  });

  testWidgets('like and comment actions update the selected post', (
    tester,
  ) async {
    final fixture = await _fixture([_post('engagement')]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(_app(fixture));
    await tester.tap(find.text('Detail title').first);
    await tester.pumpAndSettle();

    await tester.tap(
      find
          .descendant(
            of: find.byType(PostActions),
            matching: find.byType(TextButton),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(fixture.repository.postById('engagement')!.likeCount, 1);

    await tester.enterText(find.byType(TextField), 'A helpful comment');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();
    expect(
      fixture.repository.postById('engagement')!.comments.single.body,
      'A helpful comment',
    );
  });

  testWidgets('an unavailable post shows a friendly empty state', (
    tester,
  ) async {
    final fixture = await _fixture([]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      AppScope(
        services: fixture.services,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PostDetailScreen(postId: 'missing'),
        ),
      ),
    );

    expect(find.text('Post unavailable'), findsOneWidget);
    expect(
      find.text('This post may have been deleted or is no longer available.'),
      findsOneWidget,
    );
  });

  testWidgets('owner can delete the post from detail and return to feed', (
    tester,
  ) async {
    final fixture = await _fixture([_post('owned', authorId: 'me')]);
    addTearDown(fixture.dispose);
    await tester.pumpWidget(_app(fixture));
    await tester.tap(find.text('Detail title').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Post options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(fixture.repository.postById('owned'), isNull);
    expect(find.byType(PostDetailScreen), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Detail title'), findsNothing);
  });
}

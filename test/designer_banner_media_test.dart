import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/designer_banner_media.dart';

void main() {
  test('video uploads use video_url when image_url is intentionally empty', () {
    final child = <String, dynamic>{
      'type': 'video',
      'image_url': '',
      'video_url': 'https://cdn.example.com/banner.mp4',
      'source_url': 'https://cdn.example.com/banner.mp4',
    };
    expect(designerChildMediaUrl(child), 'https://cdn.example.com/banner.mp4');
    expect(designerChildIsVideo(child), isTrue);
  });

  test('image children prefer their image URL', () {
    final child = <String, dynamic>{
      'type': 'image',
      'image_url': 'https://cdn.example.com/banner.webp',
      'source_url': 'https://cdn.example.com/original.jpg',
    };
    expect(designerChildMediaUrl(child), 'https://cdn.example.com/banner.webp');
    expect(designerChildIsVideo(child), isFalse);
  });

  test('video MIME type is enough to identify a media-library upload', () {
    final child = <String, dynamic>{
      'mime_type': 'video/mp4',
      'source_url': 'https://cdn.example.com/banner',
    };
    expect(designerChildMediaUrl(child), 'https://cdn.example.com/banner');
    expect(designerChildIsVideo(child), isTrue);
  });

  test('video file extensions are detected when MIME metadata is absent', () {
    expect(
      designerChildIsVideo({'source_url': 'https://cdn.example.com/banner.webm?token=1'}),
      isTrue,
    );
    expect(
      designerChildIsVideo({'source_url': 'https://cdn.example.com/banner.png'}),
      isFalse,
    );
  });
}

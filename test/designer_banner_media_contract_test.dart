import 'package:flutter_test/flutter_test.dart';
import 'package:glowhit_shopping/designer_banner_media.dart';

void main() {
  test('video_url wins when image_url is empty', () {
    final value = normalizeDesignerBannerMedia({
      'type': 'video',
      'image_url': '',
      'video_url': 'https://cdn.example/banner.mp4',
      'attachment_id': 81,
    });
    expect(value['media_type'], 'video');
    expect(value['media_url'], 'https://cdn.example/banner.mp4');
    expect(value['source_url'], 'https://cdn.example/banner.mp4');
    expect(value['image_url'], '');
    expect(value['video_url'], 'https://cdn.example/banner.mp4');
    expect(value['attachment_id'], 81);
  });

  test('video MIME type is recognized even without a video extension', () {
    final value = normalizeDesignerBannerMedia({
      'mime_type': 'video/mp4',
      'source_url': 'https://cdn.example/stream?id=42',
      'image_url': '',
    });
    expect(value['media_type'], 'video');
    expect(value['media_url'], 'https://cdn.example/stream?id=42');
  });

  test('MP4 URL with query parameters remains a video', () {
    final value = normalizeDesignerBannerMedia({
      'source_url': 'https://cdn.example/clip.mp4?token=abc',
    });
    expect(value['media_type'], 'video');
  });

  test('image child keeps attachment id and media URL', () {
    final value = normalizeDesignerBannerMedia({
      'type': 'image',
      'attachment_id': 17,
      'image_url': 'https://cdn.example/look.jpg',
    });
    expect(value['media_type'], 'image');
    expect(value['media_url'], 'https://cdn.example/look.jpg');
    expect(value['image_url'], 'https://cdn.example/look.jpg');
    expect(value['attachment_id'], 17);
  });

  test('empty image and video URLs do not create a renderable child', () {
    final value = normalizeDesignerBannerMedia({
      'type': 'video',
      'image_url': '',
      'video_url': '',
      'source_url': '',
    });
    expect(value['media_url'], '');
  });
}

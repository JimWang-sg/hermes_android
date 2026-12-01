// Video URLs + bare-URL linkifying: a markdown image pointing at an .mp4
// must play inline, and a bare LAN URL with a port must become tappable.
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_mobile/design.dart';

void main() {
  test('isVideoUrl recognises video extensions, ignoring query strings', () {
    expect(isVideoUrl('https://n.uguu.se/bBTrUCTwlUkB.mp4'), true);
    expect(isVideoUrl('http://192.168.0.181:8090/x_2127138133376712904.mp4'), true);
    expect(isVideoUrl('https://example.com/clip.MOV?token=abc'), true);
    expect(isVideoUrl('https://example.com/clip.webm#t=5'), true);
    expect(isVideoUrl('https://example.com/photo.jpg'), false);
    expect(isVideoUrl('https://example.com/photo.png?x=1'), false);
    expect(isVideoUrl('https://example.com/noext'), false);
    expect(isVideoUrl('https://example.com/mp4'), false);
  });

  test('galImageName strips extension, query and fragment', () {
    expect(galImageName('/home/ubuntu/hermes-shim/outbox/beauty_portrait.png'),
        'beauty_portrait');
    expect(galImageName('https://example.com/img/photo.jpg?x=1'), 'photo');
    expect(galImageName('https://example.com/img'), 'img');
    expect(galImageName('https://example.com/'), 'hermes-image');
    expect(galImageName('data:image/png;base64,iVBORw0KGgo='), 'hermes-image');
  });

  test('isServerPath recognises server-disk paths, not URLs', () {
    expect(isServerPath('/home/ubuntu/hermes-shim/outbox/beauty_portrait.png'),
        true);
    expect(isServerPath('file:///home/ubuntu/hermes-shim/outbox/x.png'), true);
    expect(isServerPath('https://n.uguu.se/bBTrUCTwlUkB.mp4'), false);
    expect(isServerPath('http://192.168.0.181:8090/x.mp4'), false);
    expect(isServerPath('MEDIA:/home/ubuntu/x.png'), false);
  });

  test('serverPathOf strips a file:// prefix', () {
    expect(serverPathOf('file:///home/ubuntu/x.png'), '/home/ubuntu/x.png');
    expect(serverPathOf('/home/ubuntu/x.png'), '/home/ubuntu/x.png');
  });

  test('linkifyBareUrls wraps a bare LAN URL with a port', () {
    const body =
        '局域网地址（已验证可访问，200/video/mp4）：\n\nhttp://192.168.0.181:8090/x_2127138133376712904.mp4\n\n手机连同一 WiFi 直接打开即可下载或在线播放。';
    expect(
        linkifyBareUrls(body),
        '局域网地址（已验证可访问，200/video/mp4）：\n\n'
        '[http://192.168.0.181:8090/x_2127138133376712904.mp4](http://192.168.0.181:8090/x_2127138133376712904.mp4)\n\n'
        '手机连同一 WiFi 直接打开即可下载或在线播放。');
  });

  test('linkifyBareUrls leaves links, images, angle autolinks and code alone',
      () {
    expect(linkifyBareUrls('[下载](http://192.168.0.181:8090/x.mp4)'),
        '[下载](http://192.168.0.181:8090/x.mp4)');
    expect(linkifyBareUrls('![视频](https://n.uguu.se/bBTrUCTwlUkB.mp4)'),
        '![视频](https://n.uguu.se/bBTrUCTwlUkB.mp4)');
    expect(linkifyBareUrls('见 <https://example.com/a>。'),
        '见 <https://example.com/a>。');
    expect(linkifyBareUrls('`http://192.168.0.181:8090/x.mp4`'),
        '`http://192.168.0.181:8090/x.mp4`');
    expect(linkifyBareUrls('```\nhttp://192.168.0.181:8090/x.mp4\n```'),
        '```\nhttp://192.168.0.181:8090/x.mp4\n```');
  });

  test('linkifyBareUrls strips trailing sentence punctuation', () {
    expect(linkifyBareUrls('详见 http://192.168.0.181:8090/x.mp4。'),
        '详见 [http://192.168.0.181:8090/x.mp4](http://192.168.0.181:8090/x.mp4)。');
    expect(linkifyBareUrls('地址是 http://example.com/a。'),
        '地址是 [http://example.com/a](http://example.com/a)。');
  });
}

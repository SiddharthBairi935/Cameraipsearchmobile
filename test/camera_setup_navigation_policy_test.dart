import 'package:flutter_test/flutter_test.dart';
import 'package:camera_ip_search_mobile/services/camera_setup_navigation_policy.dart';

void main() {
  const camera = 'http://192.168.1.20/';
  test('allows same-host HTTP and HTTPS navigation', () {
    expect(CameraSetupNavigationPolicy.allows(Uri.parse(camera), Uri.parse(camera)), isTrue);
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('https://192.168.1.20/login'), Uri.parse(camera)), isTrue);
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('http://192.168.1.20:8080/setup'), Uri.parse(camera)), isTrue);
  });
  test('blocks external hosts and host lookalikes', () {
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('http://example.com/'), Uri.parse(camera)), isFalse);
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('http://192.168.1.200/'), Uri.parse(camera)), isFalse);
  });
  test('blocks non-web schemes and embedded credentials', () {
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('file:///etc/passwd'), Uri.parse(camera)), isFalse);
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('javascript:alert(1)'), Uri.parse(camera)), isFalse);
    expect(CameraSetupNavigationPolicy.allows(Uri.parse('http://user:pass@192.168.1.20/'), Uri.parse(camera)), isFalse);
  });
  test('blocks HTTPS downgrade unless user explicitly chooses HTTP fallback', () {
    final secureCamera = Uri.parse('https://192.168.1.20:8443/');
    final insecurePage = Uri.parse('http://192.168.1.20:8080/setup');
    expect(CameraSetupNavigationPolicy.allows(insecurePage, secureCamera), isFalse);
    expect(CameraSetupNavigationPolicy.allows(insecurePage, secureCamera, allowHttpFallback: true), isTrue);
  });
}

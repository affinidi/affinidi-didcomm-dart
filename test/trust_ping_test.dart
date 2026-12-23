import 'package:didcomm/didcomm.dart';
import 'package:test/test.dart';

void main() {
  group('Ping Response Message', () {
    // The thread id links a ping response to its ping, so it must survive
    // construction and a JSON round trip.
    test('keeps the thread id of the ping it answers', () {
      const pingId = 'ping-1';
      final responseMessage = PingResponseMessage(
        id: 'ping-response-1',
        threadId: pingId,
      );

      final json = responseMessage.toJson();
      final actualMessage = PingResponseMessage.fromJson(json);

      expect(responseMessage.threadId, pingId);
      expect(json['thid'], pingId);
      expect(actualMessage.threadId, pingId);
    });
  });
}

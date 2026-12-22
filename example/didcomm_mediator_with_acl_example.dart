import 'package:didcomm/didcomm.dart';
import 'package:ssi/ssi.dart';
import 'package:uuid/uuid.dart';

import '../test/example_configs.dart';

void main() async {
  // Run commands below in your terminal to generate keys for Alice and Bob:
  // openssl ecparam -name prime256v1 -genkey -noout -out example/keys/alice_private_key.pem
  // openssl ecparam -name prime256v1 -genkey -noout -out example/keys/bob_private_key.pem

  // Create and run a DIDComm mediator, for instance https://github.com/affinidi/affinidi-tdk-rs/tree/main/crates/affinidi-messaging/affinidi-messaging-mediator or with https://portal.affinidi.com.
  // Configure ACL.
  // Copy its DID Document URL into example/mediator/mediator_did.txt.
  final aliceKeyStore = InMemoryKeyStore();
  final aliceWallet = PersistentWallet(aliceKeyStore);

  final bobKeyStore = InMemoryKeyStore();
  final bobWallet = PersistentWallet(bobKeyStore);

  final aliceDidManager = DidKeyManager(
    wallet: aliceWallet,
    store: InMemoryDidStore(),
  );

  final bobDidManager = DidKeyManager(
    wallet: bobWallet,
    store: InMemoryDidStore(),
  );

  final aliceKeyId = 'alice-key-1';
  await aliceWallet.generateKey(keyId: aliceKeyId, keyType: KeyType.p256);

  await aliceDidManager.addVerificationMethod(aliceKeyId);
  final aliceDidDocument = await aliceDidManager.getDidDocument();

  prettyPrint('Alice DID', object: aliceDidDocument.id);

  final aliceSigner = await aliceDidManager.getSigner(
    aliceDidDocument.assertionMethod.first.id,
  );

  final bobKeyId = 'bob-key-1';
  await bobWallet.generateKey(keyId: bobKeyId, keyType: KeyType.p256);

  await bobDidManager.addVerificationMethod(bobKeyId);
  final bobDidDocument = await bobDidManager.getDidDocument();

  prettyPrint('Bob DID Document', object: bobDidDocument);

  final bobMediatorDocument = await UniversalDIDResolver.defaultResolver
      .resolveDid(await readDid(mediatorDidPath));

  prettyPrint('Bob Mediator Document', object: bobMediatorDocument);

  final alicePlainTextMassage = PlainTextMessage(
    id: const Uuid().v4(),
    from: aliceDidDocument.id,
    to: [bobDidDocument.id],
    type: Uri.parse('https://didcomm.org/example/1.0/message'),
    body: {'content': 'Hello, Bob!'},
  );

  alicePlainTextMassage['custom-header'] = 'custom-value';

  prettyPrint('Plain Text Message for Bob', object: alicePlainTextMassage);

  final aliceSignedAndEncryptedMessage =
      await DidcommMessage.packIntoSignedAndEncryptedMessages(
        alicePlainTextMassage,
        keyType: [bobDidDocument].getCommonKeyTypesInKeyAgreements().first,
        recipientDidDocuments: [bobDidDocument],
        keyWrappingAlgorithm: KeyWrappingAlgorithm.ecdhEs,
        encryptionAlgorithm: EncryptionAlgorithm.a256cbc,
        signer: aliceSigner,
      );

  prettyPrint(
    'Encrypted and Signed Message by Alice',
    object: aliceSignedAndEncryptedMessage,
  );

  final createdTime = DateTime.now().toUtc();
  final expiresTime = createdTime.add(const Duration(seconds: 60));

  final forwardMessage = ForwardMessage(
    id: const Uuid().v4(),
    from: aliceDidDocument.id,
    to: [bobMediatorDocument.id],
    next: bobDidDocument.id,
    expiresTime: expiresTime,
    attachments: [
      Attachment(
        mediaType: 'application/json',
        data: AttachmentData(
          base64: base64UrlEncodeNoPadding(
            aliceSignedAndEncryptedMessage.toJsonBytes(),
          ),
        ),
      ),
    ],
  );

  prettyPrint(
    'Forward Message for Mediator that wraps Encrypted Message for Bob',
    object: forwardMessage,
  );

  // Alice is going to use Bob's Mediator to send him a message
  final aliceMediatorClient = await MediatorClient.init(
    mediatorDidDocument: bobMediatorDocument,
    didManager: aliceDidManager,
    authorizationProvider: await AffinidiAuthorizationProvider.init(
      mediatorDidDocument: bobMediatorDocument,
      didManager: aliceDidManager,
    ),
    forwardMessageOptions: const ForwardMessageOptions(
      shouldSign: true,
      keyWrappingAlgorithm: KeyWrappingAlgorithm.ecdhEs,
      encryptionAlgorithm: EncryptionAlgorithm.a256cbc,
    ),
  );

  // Alice shall not send a message
  try {
    await aliceMediatorClient.sendMessage(forwardMessage);
    throw Exception(
      'No error, Alice did send a message, are we using a mediator with explicit allow per DID?',
    );
  } on MediatorClientException catch (e) {
    // Mediators before 0.25 name the reason; later ones only say the
    // delivery was refused. They hide the reason on purpose, so a sender
    // cannot learn whether the recipient exists or what its ACLs allow.
    final isAccessListDenial =
        e.innerMessage.contains(
          'Delivery blocked due to ACLs (access_list denied)',
        ) ||
        e.innerMessage.contains('e.p.delivery.refused');

    if (!isAccessListDenial) {
      throw Exception('Unexpected error occurred: ${e.innerMessage}');
    }
    prettyPrint('Expected error occurred', object: e.innerMessage);
  } catch (e) {
    throw Exception('Unexpected error occurred: $e');
  }

  final bobMediatorClient = await MediatorClient.init(
    mediatorDidDocument: bobMediatorDocument,
    didManager: bobDidManager,
    authorizationProvider: await AffinidiAuthorizationProvider.init(
      mediatorDidDocument: bobMediatorDocument,
      didManager: bobDidManager,
    ),
    forwardMessageOptions: const ForwardMessageOptions(
      shouldSign: true,
      keyWrappingAlgorithm: KeyWrappingAlgorithm.ecdhEs,
      encryptionAlgorithm: EncryptionAlgorithm.a256cbc,
    ),
  );

  // Bob needs to add Alice's DID to their ACL...
  final bobAccessListUpdateMessage = TrustTaskMessage(
    id: const Uuid().v4(),
    document: AccessListUpdateTask(
      issuer: bobDidDocument.id,
      mediatorDid: bobMediatorDocument.id,
      add: [aliceDidDocument.id],
    ),
    expiresTime: expiresTime,
  );

  prettyPrint('bobAccessListUpdateMessage', object: bobAccessListUpdateMessage);

  final bobAccessListUpdateSentMessage = await bobMediatorClient.sendTrustTask(
    bobAccessListUpdateMessage,
  );

  prettyPrint(
    'bobAccessListUpdateSentMessage',
    object: bobAccessListUpdateSentMessage,
  );

  // ...only then Alice can send a message
  final sentMessage = await aliceMediatorClient.sendMessage(forwardMessage);

  prettyPrint('Encrypted and Signed Forward Message', object: sentMessage);
  prettyPrint('Bob is fetching messages...');

  final messages = await bobMediatorClient.fetchMessages();

  for (final message in messages) {
    prettyPrint('Raw message received by Bob via Mediator', object: message);

    final originalPlainTextMessage =
        await DidcommMessage.unpackToPlainTextMessage(
          message: message,
          recipientDidManager: bobDidManager,
          expectedMessageWrappingTypes: [
            MessageWrappingType.anoncryptSignPlaintext,
            MessageWrappingType.authcryptSignPlaintext,
            MessageWrappingType.authcryptPlaintext,
            MessageWrappingType.anoncryptAuthcryptPlaintext,
          ],
        );

    prettyPrint(
      'Unpacked Plain Text Message received by Bob via Mediator',
      object: originalPlainTextMessage,
    );
  }
}

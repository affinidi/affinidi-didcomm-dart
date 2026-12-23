import 'dart:convert';

import 'package:json_annotation/json_annotation.dart';
import 'package:ssi/ssi.dart';

import '../../../../didcomm.dart';

part 'signed_message.g.dart';
part 'signed_message.own_json_props.g.dart';

/// Represents a DIDComm v2 Signed Message as defined in the DIDComm Messaging specification.
///
/// See: https://identity.foundation/didcomm-messaging/spec/#didcomm-signed-messages
@OwnJsonProperties()
@JsonSerializable(includeIfNull: false, explicitToJson: true)
class SignedMessage extends DidcommMessage {
  /// The default media type for signed DIDComm messages as per the spec.
  static final mediaType = 'application/didcomm-signed+json';
  static final _jwsHeaderConverter = const JwsHeaderConverter();

  /// The base64url-encoded payload (the inner message).
  final String payload;

  /// List of signatures over the payload.
  final List<Signature> signatures;

  /// Constructs a [SignedMessage].
  ///
  /// [payload]: The base64url-encoded payload.
  /// [signatures]: List of signatures over the payload.
  SignedMessage({required this.payload, required this.signatures});

  /// Packs a [DidcommMessage] into a [SignedMessage] using the provided [signer].
  ///
  /// [message]: The message to sign.
  /// [signer]: The signer to use for signing the message.
  ///
  /// Returns a [SignedMessage] containing the signed payload.
  static Future<SignedMessage> pack(
    DidcommMessage message, {
    required DidSigner signer,
  }) async {
    final jwsHeader = JwsHeader(
      mimeType: mediaType,
      // TODO: clarify alg with SSI
      algorithm: signer.signatureScheme.alg!,
      curve: signer.signatureScheme.crv,
    );

    final encodedPayload = base64UrlEncodeNoPadding(message.toJsonBytes());
    final encodedHeader = _jwsHeaderConverter.toJson(jwsHeader);

    final signingInput = ascii.encode('$encodedHeader.$encodedPayload');

    final signatures = [
      Signature(
        signature: await signer.sign(signingInput),
        protected: encodedHeader,
        header: SignatureHeader(keyId: signer.didKeyId),
      ),
    ];

    final signedMessage = SignedMessage(
      payload: encodedPayload,
      signatures: signatures,
    );

    return signedMessage;
  }

  /// Unpacks the signed message and verifies signature, returning the inner message as a JSON map.
  /// Unlike [DidcommMessage.unpackToPlainTextMessage], this method does not recursively unpack nested messages, but
  /// returns the top most message from the payload.
  ///
  /// Throws an [Exception] if the signature is invalid, and an [SsiException]
  /// if a signing key cannot be used; see [areSignaturesValid].
  Future<Map<String, dynamic>> unpack() async {
    if (!(await areSignaturesValid())) {
      throw Exception('Invalid signature was found');
    }

    final payloadBytes = base64UrlDecodeWithPadding(payload);
    final innerMessage = json.decode(utf8.decode(payloadBytes));

    return innerMessage as Map<String, dynamic>;
  }

  /// Verifies all signatures in the message.
  ///
  /// DIDComm v2 requires every signing key to be an authentication key of
  /// the signer's DID, so a key the signer's DID document lists only for
  /// another purpose (such as assertionMethod or keyAgreement) is refused.
  ///
  /// Returns false if a signature does not verify against its key, true if
  /// all of them do.
  ///
  /// Throws instead of returning false when a signing key cannot be used at
  /// all, so callers that test the result in an `if` must also handle the
  /// exception. Either way the message must be rejected. Throws an
  /// [SsiException] if:
  /// - a signer's DID cannot be resolved;
  /// - a signing key is not in the signer's DID document;
  /// - a signing key is not an authentication key of the signer's DID;
  /// - the signature algorithm does not match the signing key's type.
  Future<bool> areSignaturesValid() async {
    for (final signature in signatures) {
      final jwsHeader = _jwsHeaderConverter.fromJson(signature.protected);
      final signatureScheme = SignatureScheme.fromAlg(jwsHeader.algorithm);

      final verifier = await DidVerifier.create(
        algorithm: signatureScheme,
        issuerDid: getDidFromId(signature.header.keyId),
        kid: signature.header.keyId,
        relationship: VerificationRelationship.authentication,
      );

      final isValid = verifier.verify(
        ascii.encode('${signature.protected}.$payload'),
        signature.signature,
      );

      if (!isValid) {
        return false;
      }
    }

    return true;
  }

  /// Checks if the given [message] map is a signed message by verifying required properties.
  static bool isSignedMessage(Map<String, dynamic> message) {
    return _$ownJsonProperties.every((prop) => message.containsKey(prop));
  }

  /// Creates a [SignedMessage] from a JSON map.
  ///
  /// [json]: The JSON map representing the signed message.
  factory SignedMessage.fromJson(Map<String, dynamic> json) {
    final message = _$SignedMessageFromJson(json)
      ..assignCustomHeaders(json, _$ownJsonProperties);

    return message;
  }

  /// Serializes the signed message to a JSON map, including custom headers.
  @override
  Map<String, dynamic> toJson() =>
      withCustomHeaders(_$SignedMessageToJson(this));
}

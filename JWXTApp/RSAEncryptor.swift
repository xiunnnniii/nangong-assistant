import Foundation
import Security

/// 正方教务登录的 RSA 密码加密。
///
/// 正方登录页通过 /xtgl/login_getPublicKey.html 返回 base64 编码的 modulus 和 exponent，
/// 前端用 RSA PKCS#1 v1.5 加密密码后以 base64 提交。
/// 这里用 Security 框架：先把 modulus/exponent 拼成 SubjectPublicKeyInfo DER 构造 SecKey，再加密。
///
/// TODO: 以上为正方常见流程，需登录后抓包核实本校返回值格式（例如 modulus 是否带前导零、
/// 密码是否需要先反转字符串再加密等细节，个别学校有差异）。
enum RSAEncryptor {
    enum RSAError: LocalizedError {
        case invalidKeyMaterial
        case keyCreationFailed(String)
        case encryptionFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidKeyMaterial:
                return "服务器返回的加密公钥格式不正确"
            case .keyCreationFailed(let detail):
                return "构造加密公钥失败：\(detail)"
            case .encryptionFailed(let detail):
                return "密码加密失败：\(detail)"
            }
        }
    }

    /// 用 base64 的 modulus / exponent 加密明文，返回 base64 密文。
    static func encrypt(_ plaintext: String, modulusBase64: String, exponentBase64: String) throws -> String {
        guard let modulus = Data(base64Encoded: modulusBase64),
              let exponent = Data(base64Encoded: exponentBase64),
              !modulus.isEmpty, !exponent.isEmpty else {
            throw RSAError.invalidKeyMaterial
        }

        let der = subjectPublicKeyInfo(modulus: modulus, exponent: exponent)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulus.count * 8
        ]
        var error: Unmanaged<CFError>?
        guard let publicKey = SecKeyCreateWithData(der as CFData, attributes as CFDictionary, &error) else {
            throw RSAError.keyCreationFailed(error?.takeRetainedValue().localizedDescription ?? "未知错误")
        }

        guard SecKeyIsAlgorithmSupported(publicKey, .encrypt, .rsaEncryptionPKCS1) else {
            throw RSAError.encryptionFailed("当前公钥不支持 PKCS#1 v1.5 加密")
        }
        var encryptError: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(
            publicKey,
            .rsaEncryptionPKCS1,
            Data(plaintext.utf8) as CFData,
            &encryptError
        ) else {
            throw RSAError.encryptionFailed(encryptError?.takeRetainedValue().localizedDescription ?? "未知错误")
        }
        return (cipher as Data).base64EncodedString()
    }

    // MARK: - DER 拼装

    /// SubjectPublicKeyInfo ::= SEQUENCE { algorithm AlgorithmIdentifier, subjectPublicKey BIT STRING }
    /// AlgorithmIdentifier ::= SEQUENCE { OID 1.2.840.113549.1.1.1 (rsaEncryption), NULL }
    /// RSAPublicKey ::= SEQUENCE { modulus INTEGER, publicExponent INTEGER }
    private static func subjectPublicKeyInfo(modulus: Data, exponent: Data) -> Data {
        let rsaPublicKey = derSequence(derInteger(modulus) + derInteger(exponent))
        let algorithmID = derSequence(Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]))
        let bitString = derTLV(tag: 0x03, content: Data([0x00]) + rsaPublicKey) // 首字节为未用位数 0
        return derSequence(algorithmID + bitString)
    }

    private static func derSequence(_ content: Data) -> Data {
        derTLV(tag: 0x30, content: content)
    }

    private static func derInteger(_ value: Data) -> Data {
        var bytes = value
        // 去掉多余的前导零（保留至少一字节）
        while bytes.count > 1, bytes.first == 0x00 {
            bytes.removeFirst()
        }
        // 最高位为 1 时补 0x00，避免被解释为负数
        if let first = bytes.first, first & 0x80 != 0 {
            bytes = Data([0x00]) + bytes
        }
        return derTLV(tag: 0x02, content: bytes)
    }

    private static func derTLV(tag: UInt8, content: Data) -> Data {
        var result = Data([tag])
        result.append(derLength(content.count))
        result.append(content)
        return result
    }

    private static func derLength(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var remaining = length
        while remaining > 0 {
            bytes.insert(UInt8(remaining & 0xFF), at: 0)
            remaining >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}

import PanoStore
import Testing

@testable import PanoCore

@Test func detectsRealStripeSecretKey() {
    #expect(SensitiveScanner.classify("sk_live_51H8xExampleKey1234567890abcdef") == .secret)
    #expect(SensitiveScanner.classify("ghp_16CharsOfTokenABCDEFGHIJ1234567890") == .secret)
    #expect(SensitiveScanner.classify("AKIAIOSFODNN7EXAMPLE") == .secret)
}

@Test func doesNotFlagProseThatStartsLikeAKey() {
    #expect(SensitiveScanner.classify("sk- means secret key in our docs") == .none)
    #expect(SensitiveScanner.classify("The AKIA prefix identifies an access key") == .none)
}

@Test func detectsRealJWT() {
    // A standard HS256 example token (jwt.io); header {"alg":"HS256","typ":"JWT"}.
    let jwt =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
        + ".eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ"
        + ".SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    #expect(SensitiveScanner.classify(jwt) == .secret)
}

@Test func rejectsThreeDottedWordsThatAreNotJWT() {
    #expect(SensitiveScanner.classify("one.two.three") == .none)
    #expect(SensitiveScanner.classify("www.example.com") == .none)
}

@Test func detectsLuhnValidCard() {
    #expect(SensitiveScanner.classify("4242 4242 4242 4242") == .financial)  // Stripe test Visa
    #expect(SensitiveScanner.classify("5555555555554444") == .financial)  // Mastercard test
}

@Test func rejectsSixteenDigitsThatFailLuhn() {
    #expect(SensitiveScanner.classify("1234567812345678") == .none)
}

@Test func detectsValidIBAN() {
    #expect(SensitiveScanner.classify("DE89 3704 0044 0532 0130 00") == .financial)
    #expect(SensitiveScanner.classify("TR330006100519786457841326") == .financial)
}

@Test func rejectsIBANWithBadChecksum() {
    #expect(SensitiveScanner.classify("DE89 3704 0044 0532 0130 01") == .none)
}

@Test func plainTextIsNotSensitive() {
    #expect(SensitiveScanner.classify("just some copied text") == .none)
    #expect(SensitiveScanner.classify(nil) == .none)
    #expect(SensitiveScanner.classify("") == .none)
}

@Test func detectsAPIKeysInAssignmentsAndSnippets() {
    #expect(SensitiveScanner.classify("export OPENAI_API_KEY=sk-proj-1234567890abcdef") == .secret)
    #expect(SensitiveScanner.classify("export OPENAI_API_KEY=\"sk-proj-1234567890abcdef\"") == .secret)
    #expect(SensitiveScanner.classify("STRIPE_SECRET=sk_live_51H8xExampleKey1234567890abcdef") == .secret)
    #expect(SensitiveScanner.classify("{\"token\": \"ghp_16CharsOfTokenABCDEFGHIJ1234567890\"}") == .secret)
}

@Test func detectsJWTInAuthorizationHeader() {
    let jwt =
        "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
        + ".eyJzdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkpvaG4gRG9lIiwiaWF0IjoxNTE2MjM5MDIyfQ"
        + ".SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
    #expect(SensitiveScanner.classify("Authorization: Bearer \(jwt)") == .secret)
    #expect(SensitiveScanner.classify("curl -H 'Authorization: Bearer \(jwt)' https://api.example.com") == .secret)
}

@Test func detectsLabeledPaymentCard() {
    #expect(SensitiveScanner.classify("Card: 4242 4242 4242 4242") == .financial)
    #expect(SensitiveScanner.classify("Card: 4242-4242-4242-4242 (Visa)") == .financial)
}

@Test func detectsLabeledAndLowercaseIBAN() {
    #expect(SensitiveScanner.classify("IBAN: DE89 3704 0044 0532 0130 00") == .financial)
    #expect(SensitiveScanner.classify("iban: de89 3704 0044 0532 0130 00 for rent") == .financial)
}

@Test func detectsPEMPrivateKeys() {
    let rsaKey = """
        -----BEGIN RSA PRIVATE KEY-----
        MIIEowIBAAKCAQEA0Z3VS5JJcds3xfn/ygWyF8PbnGy0AHB7Mhgw
        -----END RSA PRIVATE KEY-----
        """
    #expect(SensitiveScanner.classify(rsaKey) == .secret)
    #expect(SensitiveScanner.classify("-----BEGIN PRIVATE KEY-----\nabc") == .secret)
    #expect(SensitiveScanner.classify("-----BEGIN OPENSSH PRIVATE KEY-----\nabc") == .secret)
    #expect(SensitiveScanner.classify("-----BEGIN PUBLIC KEY-----\nabc") == .none)
    #expect(SensitiveScanner.classify("-----BEGIN CERTIFICATE-----\nabc") == .none)
}

@Test func detectsCredentialedURIs() {
    #expect(SensitiveScanner.classify("postgres://user:pass@host/db") == .secret)
    #expect(SensitiveScanner.classify("DATABASE_URL=postgres://user:s3cr3t@db.internal:5432/app") == .secret)
    #expect(SensitiveScanner.classify("https://admin:secret@api.example.com/v1") == .secret)
}

@Test func ignoresNonCredentialedURIsAndProse() {
    #expect(SensitiveScanner.classify("postgres://user:@host/db") == .none)
    #expect(SensitiveScanner.classify("redis://:pass@localhost:6379") == .none)
    #expect(SensitiveScanner.classify("https://user@host/path") == .none)
    #expect(SensitiveScanner.classify("https://example.com:8080/users/@alice") == .none)
    #expect(SensitiveScanner.classify("http://user:pass@") == .none)
    #expect(SensitiveScanner.classify("Order 12345678901234567890 confirmed") == .none)
    #expect(SensitiveScanner.classify("IBAN: DE89 3704 0044 0532 0130 001") == .none)
}

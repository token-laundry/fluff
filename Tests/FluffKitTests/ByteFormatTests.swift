import Testing

@testable import FluffKit

@Suite struct ByteFormatTests {
    @Test(arguments: [
        (Int64(0), "0 bytes"),
        (1, "1 byte"),
        (2, "2 bytes"),
        (999, "999 bytes"),
        (1000, "1.0 KB"),
        (1500, "1.5 KB"),
        (99_940, "99.9 KB"),
        (99_960, "100 KB"),
        (999_400, "999 KB"),
        (999_500, "1.0 MB"),
        (1_700_000_000, "1.7 GB"),
        (14_000_000_000, "14.0 GB"),
        (72_449_000_000, "72.4 GB"),
        (460_000_000_000, "460 GB"),
        (999_999_999_999, "1.0 TB"),
        (2_000_000_000_000_000, "2.0 PB"),
        (Int64.max, "9.2 EB"),
    ])
    func formatsUnsigned(bytes: Int64, expected: String) {
        #expect(ByteFormat.string(bytes) == expected)
    }

    @Test func formatsNegativeValues() {
        #expect(ByteFormat.string(-1) == "-1 byte")
        #expect(ByteFormat.string(-1_500_000) == "-1.5 MB")
        #expect(ByteFormat.string(Int64.min) == "-9.2 EB")
    }

    @Test func signedStringAddsPlusToGrowthOnly() {
        #expect(ByteFormat.signedString(8_200_000_000) == "+8.2 GB")
        #expect(ByteFormat.signedString(0) == "0 bytes")
        #expect(ByteFormat.signedString(-3_100_000_000) == "-3.1 GB")
    }
}

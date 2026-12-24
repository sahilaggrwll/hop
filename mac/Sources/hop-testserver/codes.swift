import HopCore

/// Messages and the code each should give, or nil where there is none.
private let samples: [(String, String?)] = [
    ("Your verification code is 482913. Do not share it.", "482913"),
    ("482913 is your WhatsApp code", "482913"),
    ("G-771204 is your Google verification code.", "771204"),
    ("Use 123-456 to log in. This one-time code expires in 10 minutes.", "123456"),
    ("OTP for txn of Rs 25000 at AMAZON on card ending 4411 is 903312. Valid till 21:45.", "903312"),
    ("903312 is OTP for card no 4411", "903312"),
    ("Rs.5000.00 debited. OTP: 8841", "8841"),
    ("INR 1,200 at Swiggy. 553201 is the OTP. Call 18001234567 if not you", "553201"),
    ("Your code: 7KX2P9", "7KX2P9"),
    ("आपका ओटीपी 662817 है", "662817"),
    ("Tu código es 5521", "5521"),
    ("Table at 8? Meet at 1930", nil),
    ("Your order 4471982 has shipped", nil),
    ("Rs 25000 credited to your account", nil),
    ("Can you review my code before 5:30?", nil),
    ("The door code changed, ask Ann", nil),
]

func checkCodes() -> Bool {
    var allRight = true
    for (text, expected) in samples {
        let found = OneTimeCode(in: text)
        let covered = expected == nil || found?.hidden.contains(found!.code) == false
        let right = found?.code == expected && covered
        allRight = allRight && right
        print(right ? "  ok   " : "  FAIL ", text, right ? "" : "-> \(found?.code ?? "none") / \(found?.hidden ?? "")")
    }
    return allRight
}

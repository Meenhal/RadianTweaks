// Fixes typing mistakes, using the words there are.

struct Typos {
    private let words: [(letters: [Unicode.Scalar], count: Int)]

    /// Words that are used more win a tie.
    init(_ words: [String]) {
        self.words = Dictionary(words.map { ($0, 1) }, uniquingKeysWith: +).sorted { $0.key < $1.key }.map { (Array($0.key.unicodeScalars), $0.value) }
    }

    /// The closest word, or the start of one, as the rest may not be typed yet. Nil if nothing is close.
    func fix(_ word: String) -> String? {
        let typed = Array(word.unicodeScalars), most = typed.count < 4 ? 0 : typed.count < 8 ? 1 : 2
        guard most > 0 else { return nil }
        var best: (fix: ArraySlice<Unicode.Scalar>, rank: (Int, Int, Int))?
        for (letters, count) in words where letters.count >= typed.count - most {
            for (length, mistakes) in Self.mistakes(typed, letters).enumerated() where mistakes <= most && length > 2 {
                if mistakes > 1 && letters[0] != typed[0] { continue }  // too far off
                let rank = (mistakes, length == letters.count ? 0 : 1, -count)
                if best == nil || rank < best!.rank { best = (letters[..<length], rank) }
            }
        }
        return best.map { fix in String(String.UnicodeScalarView(fix.fix)) }
    }

    /// How many letters are missing, extra, wrong or swapped, compared with the first 0, 1, 2… letters of a word.
    private static func mistakes(_ typed: [Unicode.Scalar], _ word: [Unicode.Scalar]) -> [Int] {
        var older: [Int] = [], old = Array(0...word.count)
        for i in 1...typed.count {
            var row = [i]
            for j in 1...max(word.count, 1) where j <= word.count {
                var least = min(old[j] + 1, row[j - 1] + 1, old[j - 1] + (typed[i - 1] == word[j - 1] ? 0 : 1))
                if i > 1, j > 1, typed[i - 1] == word[j - 2], typed[i - 2] == word[j - 1] { least = min(least, older[j - 2] + 1) }
                row.append(least)
            }
            (older, old) = (old, row)
        }
        return old
    }
}

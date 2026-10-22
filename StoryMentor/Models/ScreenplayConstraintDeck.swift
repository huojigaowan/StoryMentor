import Foundation

/// 约束牌: a short local deck of constraints the author draws onto the board
/// and then bends the neighbouring cards to meet. Drawing never calls a model:
/// a constraint a model makes up falls back on the model's usual images.
/// The wording is this app's own.
nonisolated enum ScreenplayConstraintDeck {
    /// The title a drawn card carries; 推回 tells the model what such a card is.
    static let title = "约束"

    static let cards = [
        "得利最多的人，是看起来受害最深的那一个。",
        "这个秘密，已经被最不该知道的人知道了。",
        "主角得到了想要的东西，麻烦正是从这里开始。",
        "让对手说对一件事。",
        "最关键的信息，由一个正在说谎的人说出来。",
        "把这场戏放到最不适合谈这件事的地方。",
        "主角这次的退路，是他上一次亲手堵上的。",
        "两个人要同一样东西，只能有一个人拿到。",
        "拿掉这一场里最会说话的那个人。",
        "来帮忙的人，带来的麻烦比对手还大。",
        "观众比主角先知道一件事，而且是坏事。",
        "一个小物件第三次出现时，意思变了。",
        "赢的办法，正是主角最瞧不起的那种。",
        "在最该开口的时候，让人物什么都不说。",
    ]

    /// The title a drawn 换条件 card carries.
    static let conditionTitle = "条件"

    /// 换条件牌: the same card under another condition. Each asks what
    /// changes and what stays; seeing a beat again under a different
    /// condition is how its familiar reading comes loose.
    static let conditions = [
        "如果这件事换到一个所有人都得压低声音的地方：什么会变，什么不变？",
        "如果这个人物比现在穷得多：什么会变，什么不变？",
        "如果这是全剧的最后一场：什么会变，什么不变？",
        "如果从对手的眼睛看这一场：什么会变，什么不变？",
        "如果从最爱主角的那个人眼睛看：什么会变，什么不变？",
        "如果从一个毫不在乎的旁观者眼睛看：什么会变，什么不变？",
        "如果把它当成喜剧来演：什么会变，什么不变？",
        "如果这是十年后某个人的回忆：什么会变，什么不变？",
        "如果这是一份事后的笔录：什么会变，什么不变？",
        "如果这是一个配角事后写的一封信：什么会变，什么不变？",
        "如果时间只剩五分钟：什么会变，什么不变？",
        "如果多了一个不该在场的人：什么会变，什么不变？",
        "如果所有人都早就知道真相：什么会变，什么不变？",
        "如果这件事发生在一个节日里：什么会变，什么不变？",
    ]

    nonisolated enum Deck {
        case constraints, conditions

        var title: String {
            switch self {
            case .constraints: ScreenplayConstraintDeck.title
            case .conditions: ScreenplayConstraintDeck.conditionTitle
            }
        }

        var cards: [String] {
            switch self {
            case .constraints: ScreenplayConstraintDeck.cards
            case .conditions: ScreenplayConstraintDeck.conditions
            }
        }
    }

    /// Titles of cards whose words are not the author's: drawn from a deck,
    /// or a 发现 the author kept from 看一眼.
    static let titles: Set<String> = [title, conditionTitle, BoardGlance.cardTitle]

    /// A constraint not on the board yet; once every one is there, any.
    static func draw(excluding onBoard: Set<String>,
                     using generator: inout some RandomNumberGenerator) -> String {
        draw(from: .constraints, excluding: onBoard, using: &generator)
    }

    /// A card not on the board yet; once every one is there, any card.
    static func draw(from deck: Deck, excluding onBoard: Set<String>,
                     using generator: inout some RandomNumberGenerator) -> String {
        let cards = deck.cards
        let unused = cards.filter { !onBoard.contains($0) }
        return (unused.isEmpty ? cards : unused).randomElement(using: &generator) ?? cards[0]
    }
}

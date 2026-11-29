import Foundation
import HaloCore

/// Scripts that sound like real people, for the Home / editor / launch renders. Never saved.
enum SampleScripts {
    static let toast = """
    Hi everyone. For those who don’t know me, I’m Sam, and I’ve known Daniel since we were eleven and he tried to sell me my own bike.

    [look at Daniel]

    He has not changed much. He still negotiates everything, he still can’t whistle, and he still calls his mum every Sunday, which I used to make fun of until I realised it’s the best thing about him.

    Then he met Priya. The first time he mentioned her, he talked for forty minutes and forgot to ask how I was. I knew right then.

    [pause]

    Priya, you’ve made my oldest friend kinder, calmer, and much better dressed. We’re all very grateful, especially for the last one.

    So I’d like you all to raise your glasses. To Priya and Daniel: may your arguments be short, your Sundays be long, and may he never, ever sell you a bike.
    """

    static let lecture = """
    Good morning. Last week we left off with a question: why does a ball thrown in a moving train land back in your hand?

    [write "frames of reference" on the board]

    Today we answer it properly, and in the process we’ll throw out an idea most of you have held since you were six.

    Here’s the plan. Twenty minutes on Galilean relativity, a short break, then we look at the experiment that broke it.
    """

    static let youtube = """
    So I tried to bake bread every day for a month. Some of it was great. Some of it set off the smoke alarm twice.

    Today I’m showing you all thirty loaves, what went wrong, and the one change that fixed almost everything.
    """

    static let thesis = """
    Thank you to the committee, and thank you all for coming.

    My work asks a simple question: what happens to a person’s voice when they read aloud while looking somewhere else?

    Over the next forty minutes I’ll walk you through three studies, the one result that surprised me, and what I think it means for anyone who speaks for a living.
    """

    static let openMic = """
    - The landlord who only texts in capital letters
    - Learning to drive at thirty
    - My mum’s voicemails are short films
    - The dog that runs the household
    - Callback: the landlord, in person
    """

    static let podcast = """
    Welcome back. Today’s guest builds instruments out of things people throw away, and she brought one with her.

    Before we start, a quick thank you to everyone who wrote in about last week’s episode.
    """

    /// Pads a script with more of its own kind of talk, so its run time reads true. The padding sits far below
    /// anything a render shows.
    private static func long(_ text: String, words: Int) -> String {
        let filler = "And then a little more to say, the way you would if the room were listening. "
        let have = TextNormalizer.tokenize(text).count
        guard have < words else { return text }
        return text + "\n\n" + String(repeating: filler, count: (words - have) / 15 + 1)
    }

    /// The library for renders, most recent first.
    static func library(now: Date = Date()) -> [ScriptDocument] {
        [
            ScriptDocument(title: "Best man toast", body: toast, updatedAt: now.addingTimeInterval(-120)),
            ScriptDocument(title: "Lecture 4 intro", body: long(lecture, words: 610), updatedAt: now.addingTimeInterval(-3600 * 5)),
            ScriptDocument(title: "YouTube intro", body: long(youtube, words: 170), updatedAt: now.addingTimeInterval(-86400)),
            ScriptDocument(title: "Open mic set", body: openMic, mode: .points, updatedAt: now.addingTimeInterval(-86400 * 2)),
            ScriptDocument(title: "Thesis defense opening", body: long(thesis, words: 980), updatedAt: now.addingTimeInterval(-86400 * 6)),
            ScriptDocument(title: "Podcast cold open", body: long(podcast, words: 260), updatedAt: now.addingTimeInterval(-86400 * 9)),
            ScriptDocument(title: "Welcome to Halo", body: ScriptDocument.welcome.body, updatedAt: now.addingTimeInterval(-86400 * 12)),
        ]
    }
}

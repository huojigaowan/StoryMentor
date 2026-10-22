import Testing
@testable import StoryMentor

struct LibraryTablePasteTests {
    /// As Gemini's page copies it: each row's closing `|` drops below an empty line.
    @Test func geminiRowsComeBackOnOneLine() {
        let pasted = """
        一、 核心大脑机制

        | 核心维度 | 关键概念 | 运作机制与核心要点 |
        | --- | --- | --- |
        | **双重思维模式** | **专注模式（Focused Mode）** | 以前额叶皮层为中心，注意力高度集中。

         |
        | | **发散模式（Diffuse Mode）** | 与大脑静息状态相关，注意力放松。

         |
        | **大脑生理基础** | **能耗与潜意识** | 人脑重约 3 磅。

         |

        之后的正文。
        """
        let expected = """
        一、 核心大脑机制

        | 核心维度 | 关键概念 | 运作机制与核心要点 |
        | --- | --- | --- |
        | **双重思维模式** | **专注模式（Focused Mode）** | 以前额叶皮层为中心，注意力高度集中。 |
        | | **发散模式（Diffuse Mode）** | 与大脑静息状态相关，注意力放松。 |
        | **大脑生理基础** | **能耗与潜意识** | 人脑重约 3 磅。 |

        之后的正文。
        """
        #expect(LibraryTablePaste.repairingTables(pasted) == expected)
    }

    @Test func textOutsideTablesIsUntouched() {
        let texts = [
            "普通段落，没有表格。\n\n第二段。",
            "| a | b |\n| --- | --- |\n| 1 | 2 |\n\n正文",
            // Not a table: no |---| line, so the open line stays as written.
            "| 只是一行竖线开头的字\n\n后面的段落 |",
            // A table row left open and never closed stays as it was.
            "| a | b |\n| --- | --- |\n| 1 | 2\n\n正文",
        ]
        for text in texts {
            #expect(LibraryTablePaste.repairingTables(text) == text)
        }
    }

    @Test func windowsLineEndingsStillMend() {
        let pasted = "| a | b |\r\n| --- | --- |\r\n| 1 | 二。\r\n\r\n |\r\n"
        let mended = LibraryTablePaste.repairingTables(pasted)
        #expect(mended.contains("| 1 | 二。 |"))
    }
}

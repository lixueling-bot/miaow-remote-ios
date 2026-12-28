// 开源许可：App 里带的别人写的代码（读 WavPack、APE、DSD 用的），各自许可的原文。
// 这些代码的许可要求：程序给到谁手里，许可原文就要跟到谁手里。原文在直连那部分代码里，没有那部分的版本也就没有这一页。
#if canImport(MiaowDirect)
import MiaowDirect
import SwiftUI

struct LicensesView: View {
    var body: some View {
        List {
            Section {
                Text("MIAOW 读下面这几种格式时用了这些开源代码。按它们的许可，原文附在这里。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(Lossless.notices.enumerated()), id: \.offset) { _, n in
                Section {
                    // 许可原文是英文的法律文字，不翻译、不改排版
                    Text(verbatim: n.text).font(.caption2.monospaced()).textSelection(.enabled)
                } header: {
                    Text(verbatim: n.name + " · " + n.use)
                }
            }
        }
        .navigationTitle("开源许可")
    }
}
#endif

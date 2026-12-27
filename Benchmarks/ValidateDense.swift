import AppKit
import CoreML
@testable import OTransCore

// Separate component check with a generated, known transcript. No books required.
let passage = """
昨日から降り続いた雨が朝になってようやく上がった。窓を開けると向かいの家の庭で黄色い花が揺れていた。今日は駅前の図書館で友達と待ち合わせをしている。出かける前に台所の時計を見たらまだ八時にもなっていなかった。昨夜机の上に置いたはずの切符が見当たらない。忘れ物をしないように何度も確かめたのにどうしてだろう。母に尋ねると昨日の上着の右の内側に入れたのを見たという。玄関に戻って確かめると確かに小さな白い封筒が入っていた。中には古い写真が一枚と祖父が書いた手紙があった。よく読むと隣町で夏祭りが始まる日が記されていた。どうやら僕が忘れていたのは切符だけではなかったらしい。急いで妹に電話をかけて事情を説明した。話を聞いた妹は少し笑って夕方までに迎えに来てくれると約束した。
"""
let gold = Array(passage.filter { $0.isLetter }.prefix(240))
precondition(gold.count == 240)
let root = URL(fileURLWithPath: "Models/MangaOCR")
func model(_ id: String, _ units: MLComputeUnits) throws -> MLModel {
    let c = MLModelConfiguration()
    c.computeUnits = units
    return try MLModel(contentsOf: root.appendingPathComponent(id + ".mlmodelc"), configuration: c)
}
let decoder = try MangaDecoder(encoder: model("Encoder", .cpuAndGPU), step: model("Step", .cpuOnly),
    vocab: String(contentsOf: root.appendingPathComponent("vocab.txt"), encoding: .utf8)
        .split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
let pp = try PaddleSmall(root: root)
func trial(_ size: Int, _ name: String) throws {
    let stride = size + 1, pitch = stride * 4 / 3, w = pitch * 16, h = stride * 15
    let ctx = CGContext(data:nil,width:w+64,height:h+64,bitsPerComponent:8,bytesPerRow:w+64,
        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0)!
    ctx.setFillColor(gray:1,alpha:1)
    ctx.fill(CGRect(x:0,y:0,width:w+64,height:h+64))
    ctx.translateBy(x:32,y:32)
    let font = CTFontCreateWithName(name as CFString, CGFloat(size), nil)
    ctx.setFillColor(gray:0,alpha:1)
    for (i,ch) in gold.enumerated() {
        ctx.textPosition = CGPoint(x:w-(1+i/15)*pitch+(pitch-size)/2,y:h-(i%15+1)*stride+stride/7)
        let label = NSAttributedString(string:String(ch),attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font])
        CTLineDraw(CTLineCreateWithAttributedString(label),ctx)
    }
    let page = try MangaImage(ctx.makeImage()!)
    let box = MangaRect(x:32,y:32,w:w,h:h)
    guard let grid = DenseColumns.grid(in:box,page:page) else {print(name,size,"no grid");return}
    var n = 0
    let normal: (MangaImage) throws -> MangaReading = { strip in
        try decoder.read(strip,box:MangaRect(x:0,y:0,w:strip.width,h:strip.height),margin:0)
    }
    let a = try DenseColumns.recover(box,page:page,grid:grid,read:normal)
    let b = try DenseColumns.recover(box,page:page,grid:grid,review: { line, cells in
        n += 1
        let r = try pp.read(page,cells:cells)
        if r.text == line.text {return line}
        return try ColumnConsensus.revise(line,cells:cells.starts.count,first:r,
            second:pp.read(page,cells:cells,alternate:true))
    },read:normal)
    guard let a, let b else {print(name,size,n,"no recovery");return}
    print(name,size,grid.centers.count,n,a.map(\.text).joined(),b.map(\.text).joined())
}
print("reference", String(gold))
for font in ["HiraginoSans-W3", "HiraMinProN-W3"] {
    for size in [10,12,14,16,18] { try trial(size,font) }
}

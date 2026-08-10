// OCR 截图文字 — macOS Vision framework
// 用法: swiftc -O -framework Vision -framework AppKit -o /tmp/ocr ocr_screenshots.swift && /tmp/ocr 1.png 2.png 3.png
import Vision
import AppKit
import Foundation

let args = CommandLine.arguments
guard args.count > 1 else {
    print("usage: ocr <image> [image...]")
    exit(1)
}

for path in args.dropFirst() {
    guard let img = NSImage(contentsOfFile: path),
          let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        print("== \(path): cannot load ==")
        continue
    }
    let request = VNRecognizeTextRequest { req, err in
        guard let obs = req.results as? [VNRecognizedTextObservation] else { return }
        print("== \(path) ==")
        for o in obs {
            if let top = o.topCandidates(1).first {
                print("  [\(String(format: "%.2f", o.boundingBox.minY))] \(top.string)")
            }
        }
    }
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["en-US", "zh-Hans"]
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    try? handler.perform([request])
}

// mac_check.swift FILE EXPECT_HDR(0|1) EXPECT_DV(0|1) EXPECT_FRAMES EXPECT_CREATIONDATE(or -)
// Prints one "FAIL ..." line per problem, or "MAC OK".
import AVFoundation
let a = CommandLine.arguments
let asset = AVURLAsset(url: URL(fileURLWithPath: a[1]))
let wantHDR = a[2] == "1", wantDV = a[3] == "1", wantFrames = Int(a[4])!, wantDate = a[5]
let sem = DispatchSemaphore(value: 0)
var fails: [String] = []
Task {
  do {
    let v = try await asset.load(.tracks).first { $0.mediaType == .video }!
    let hdr = try await v.load(.mediaCharacteristics).contains(.containsHDRVideo)
    if hdr != wantHDR { fails.append("HDR flag \(hdr), expected \(wantHDR)") }
    let fd = try await v.load(.formatDescriptions).first!
    let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] ?? [:]
    let atoms = (ext["SampleDescriptionExtensionAtoms"] as? [String: Any])?.keys.sorted() ?? []
    let dv = atoms.contains("dvvC") || atoms.contains("dvcC")
    if dv != wantDV { fails.append("Dolby Vision box \(dv), expected \(wantDV)") }
    if wantDate != "-" {
      var got = "none"
      for item in try await asset.load(.metadata) where item.identifier?.rawValue == "mdta/com.apple.quicktime.creationdate" {
        got = (try? await item.load(.stringValue)) ?? "unreadable"
      }
      if got != wantDate { fails.append("creationdate \(got), expected \(wantDate)") }
    }
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: v, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
    reader.add(out)
    reader.startReading()
    var n = 0
    while let s = out.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(s) > 0 { n += 1 } }
    if reader.status != .completed { fails.append("decode stopped: \(String(describing: reader.error))") }
    if n != wantFrames { fails.append("decoded \(n) frames, expected \(wantFrames)") }
  } catch { fails.append("error \(error)") }
  sem.signal()
}
sem.wait()
print(fails.isEmpty ? "MAC OK" : fails.map { "FAIL mac: " + $0 }.joined(separator: "\n"))

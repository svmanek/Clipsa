import AppKit

private func sampleImage() -> Data {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 660, pixelsHigh: 190,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  NSColor.white.setFill()
  NSRect(x: 0, y: 0, width: 660, height: 190).fill()
  let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 42),
                                                   .foregroundColor: NSColor.black]
  ("Тест буфера" as NSString).draw(at: NSPoint(x: 20, y: 110), withAttributes: attributes)
  ("Clipsa 2026" as NSString).draw(at: NSPoint(x: 20, y: 30), withAttributes: attributes)
  NSGraphicsContext.restoreGraphicsState()
  return rep.representation(using: .png, properties: [:])!
}

func checkRecognition(in folder: URL) throws {
  let board = NSPasteboard.withUniqueName()
  defer { board.releaseGlobally() }
  let history = try History(root: folder, board: board)
  board.clearContents()
  board.setString("sk-proj-" + String(repeating: "x", count: 50), forType: .string)
  history.poll()
  precondition(history.items.isEmpty)
  let png = sampleImage()
  board.clearContents()
  board.setData(png, forType: .png)
  history.poll()
  let image = history.items.last!
  for number in 1..<Preferences.limit {
    board.clearContents()
    board.setString("fixture-\(number)", forType: .string)
    history.poll()
  }
  let count = board.changeCount
  let shelf = try Shelf(history, Transfer(history: history))
  shelf.window.setContentSize(NSSize(width: 274, height: 600))
  shelf.scroll.frame = NSRect(x: 0, y: 118, width: 274, height: 482)
  shelf.rebuild()
  shelf.select(image.id, flags: [])
  shelf.recognize(.local)
  let deadline = Date().addingTimeInterval(15)
  let lastID = history.items.last!.id
  while history.items.last?.id == lastID && Date() < deadline {
    RunLoop.main.run(until: Date().addingTimeInterval(0.02))
  }
  let restored = try History(root: folder, board: board)
  let result = restored.items.last!
  precondition(result.kind == .text && result.text == "Тест буфера\nClipsa 2026", "Bilingual OCR failed")
  let original = try Data(contentsOf: restored.url(image))
  precondition(original == png && board.changeCount == count && restored.items.count == Preferences.limit)
  precondition(restored.items.first?.id == image.id && restored.items[1].text == "fixture-2")
  try restored.remove([image.id])
  let stale = try restored.addRecognition("late result", from: image.id)
  precondition(stale == nil && restored.items.last?.id == result.id)

  let request = try Recognition.cloudRequest(png: png, key: "test-token")
  precondition(request.url?.absoluteString == "https://api.openai.com/v1/responses" && request.httpMethod == "POST")
  precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
  let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
  let input = body["input"] as! [[String: Any]]
  let content = input[0]["content"] as! [[String: String]]
  precondition(input.count == 1 && body["model"] as? String == Recognition.model && body["store"] as? Bool == false)
  precondition(content.filter { $0["type"] == "input_image" }.compactMap { $0["image_url"] } ==
               ["data:image/png;base64," + png.base64EncodedString()])
  let success = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"Тест"}]}]}"#
  let cloudResult = try Recognition.cloudText(Data(success.utf8))
  precondition(cloudResult == "Тест")
  for invalid in [#"{"status":"incomplete","output":[]}"#,
                  #"{"status":"completed","output":[]}"#,
                  #"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal"}]}]}"#] {
    do {
      _ = try Recognition.cloudText(Data(invalid.utf8))
      preconditionFailure("Invalid response accepted")
    } catch is RecognitionError { }
  }
  precondition(Preferences.domainName.hasPrefix("local.clipsa.check.") && Preferences.isTestProfile)
  defer { try? RecognitionKey.remove() }
  try RecognitionKey.save("fixture-key")
  try RecognitionKey.save("replacement")
  let saved = try RecognitionKey.read()
  precondition(saved == "replacement")
  try RecognitionKey.remove()
  do {
    _ = try RecognitionKey.read()
    preconditionFailure("Deleted test key still readable")
  } catch RecognitionError.missingKey { }
  print("OK: bilingual Vision OCR, source retention, persistent result, unmodified pasteboard, API request and responses, isolated Keychain.")
}

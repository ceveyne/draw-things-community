import Crypto
import DataModels
import Diffusion
import Foundation
import GRPCImageServiceModels
import NNC
import SQLite3

enum HistoryVerifier {
  struct Frame {
    let code: String
    let run: Int
    let index: Int
    let count: Int
    let seed: UInt32
    let record: ResultStore.Record
    let tensor: Tensor<FloatType>
  }

  struct Outcome {
    var checks = 0
    var failures = 0
    var unmatched = 0
  }

  static func run(projectPath: String, stateDirectory: String, code: String?, newest: Int) -> Outcome {
    var outcome = Outcome()
    func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
      outcome.checks += 1
      if !ok { outcome.failures += 1 }
      print("  \(ok ? "OK    " : "FAILED") \(name)\(ok ? "" : detail().isEmpty ? "" : ": " + detail())")
    }

    var handle: OpaquePointer?
    guard sqlite3_open_v2(projectPath, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database = handle else {
      print("cannot open \(projectPath)")
      outcome.failures += 1
      return outcome
    }
    defer { sqlite3_close(database) }

    let projectName = URL(fileURLWithPath: projectPath).lastPathComponent
    let frames = loadFrames(stateDirectory: stateDirectory, project: projectName, code: code)
    guard !frames.isEmpty else {
      print("no kept results of \(projectName) in \(stateDirectory)/results (monitor mode keeps delivered results)")
      return outcome
    }

    let rows = HistoryCorrector.rows(in: database, newest: newest)
    let tensorIds = tensorIdsOfNodes(in: database)
    var nodes = [(row: HistoryCorrector.Row, table: NodeTable, tensorId: Int64)]()
    for row in rows {
      let table: NodeTable
      do { table = try HistoryCorrector.decode(row.blob) } catch {
        print("node \(row.lineage)/\(row.logicalTime) cannot be read: \(error)")
        continue
      }
      for id in tensorIds[NodeKey(lineage: row.lineage, logicalTime: row.logicalTime)] ?? [] {
        nodes.append((row, table, id))
      }
    }

    var pixelNodes = [Data: Int]()
    let graph = DynamicGraph()
    graph.openStore(projectPath, flags: [.readOnly]) { store in
      for (index, node) in nodes.enumerated() {
        guard let stored = store.read("tensor_history_\(node.tensorId)", codec: [.fpzip, .zip]) else { continue }
        let tensor = Tensor<FloatType>(from: stored)
        pixelNodes[fingerprint(of: tensor)] = index
      }
    }
    print("\(projectName): \(rows.count) node rows, \(pixelNodes.count) pictures read, \(frames.count) delivered frames to find")

    let states = TextStream.states(in: database)
    let newestLineage = states.map { $0.lineage }.max() ?? 0
    let aliases = lineageAliases(in: database)
    func resolved(_ lineage: Int64) -> Int64 {
      var current = lineage
      var steps = 0
      while let next = aliases[current], next != current, steps < 1000 {
        current = next
        steps += 1
      }
      return current
    }

    var lastJob = ""
    for frame in frames {
      let job = "\(frame.code) run \(frame.run)"
      if job != lastJob {
        print("\(job): \"\(frame.record.prompt.prefix(60))\"")
        lastJob = job
      }
      print(" frame \(frame.index + 1)/\(frame.count)")
      guard let position = pixelNodes[fingerprint(of: frame.tensor)] else {
        outcome.unmatched += 1
        outcome.failures += 1
        print("  FAILED no node of the newest \(newest) holds these pixels (not delivered yet, deleted, or the picture was changed)")
        continue
      }
      let node = nodes[position]
      print("  node \(node.row.lineage)/\(node.row.logicalTime) holds the pixels")

      if let blob = frame.record.configuration, let configuration = try? HistoryCorrector.decodeConfiguration(blob) {
        let expected = HistoryCorrector.synthetic(
          delivered: node.table, configuration: configuration, prompt: frame.record.prompt,
          negativePrompt: frame.record.negativePrompt ?? "", pointer: nil)
        let wrong = fieldsDiffering(node.table, expected, ignoring: ["seed"])
        check("configuration of the request", wrong.isEmpty, wrong.joined(separator: ", "))
      } else {
        check("configuration of the request is known", false, "the record has none")
      }

      let seed = frame.seed
      var nodeSeed: UInt64?
      if case .scalar(let bits, _)? = node.table[HistoryCorrector.slot("seed")] { nodeSeed = bits }
      check("seed \(seed)", nodeSeed == UInt64(seed), "node has \(nodeSeed.map { String($0) } ?? "none")")

      var snapshot: String?
      if case .bytes(let data)? = node.table[HistoryCorrector.slot("text_prompt")] { snapshot = String(decoding: data, as: UTF8.self) }
      check("prompt snapshot (text_prompt)", (snapshot ?? "") == frame.record.prompt, "node has \"\(snapshot ?? "")\"")

      var lineage: Int64?
      var edits: Int64?
      if case .scalar(let bits, _)? = node.table[HistoryCorrector.slot("text_lineage")] { lineage = Int64(bitPattern: bits) }
      if case .scalar(let bits, _)? = node.table[HistoryCorrector.slot("text_edits")] { edits = Int64(bitPattern: bits) }
      if let lineage = lineage, let edits = edits {

        let target = resolved(lineage)
        let here = states.first { $0.lineage == target && $0.edits == edits }
        check(
          "prompt stream point \(lineage)/\(edits)\(target == lineage ? "" : " (now lineage \(target))") holds the prompt",
          here.map { $0.positive == frame.record.prompt && $0.negative == (frame.record.negativePrompt ?? "") } ?? false,
          here.map { "it holds \"\($0.positive.prefix(60))\"" } ?? "there is no such point")

        let siblings = states.filter { $0.lineage != target && $0.edits == edits && ($0.positive != here?.positive || $0.negative != here?.negative) }
        check(
          "prompt shows whatever lineage is loaded in the app", lineage < newestLineage || siblings.isEmpty,
          "lineage \(lineage) is the newest and lineage \(siblings.map { String($0.lineage) }.joined(separator: ", ")) has another text at edit \(edits)")
      } else {
        check("prompt stream point is set", false, "text_lineage / text_edits are missing")
      }
    }
    print(
      outcome.failures == 0
        ? "HISTORY VERIFIED: \(frames.count) frames, \(outcome.checks) checks"
        : "HISTORY NOT VERIFIED: \(outcome.failures) failures (\(outcome.unmatched) frames without a node), \(outcome.checks) checks")
    return outcome
  }

  static func fingerprint(of tensor: Tensor<FloatType>) -> Data {
    var hasher = Data("\(tensor.shape)".utf8)
    hasher.append(tensor.data(using: [.fpzip, .zip]))
    return Data(SHA256.hash(data: hasher))
  }

  private static func fieldsDiffering(_ node: NodeTable, _ expected: NodeTable, ignoring: Set<String>) -> [String] {
    var names = Set(NodeLayout.configuration.map { $0.name })
    names.subtract(ignoring)
    names.subtract(HistoryCorrector.kept)
    return NodeLayout.node.enumerated().compactMap { index, field in
      names.contains(field.name) && node[index] != expected[index] ? field.name : nil
    }
  }

  private static func loadFrames(stateDirectory: String, project: String, code: String?) -> [Frame] {
    let root = URL(fileURLWithPath: stateDirectory).appendingPathComponent("results")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    var jobs = [(ResultStore.Record, URL)]()
    for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
      let directory = root.appendingPathComponent(name)
      guard let data = try? Data(contentsOf: directory.appendingPathComponent("record.json")),
        let record = try? decoder.decode(ResultStore.Record.self, from: data), record.project == project,
        code == nil || record.groupCode == code
      else { continue }
      jobs.append((record, directory))
    }
    jobs.sort { $0.0.createdAt < $1.0.createdAt }
    var frames = [Frame]()
    for (record, directory) in jobs {
      let payload = Payload(
        restoring: directory, imageCount: record.imageCount, completeImages: record.completeImages ?? 0,
        hasAudio: record.hasAudio ?? false)
      let tensors = ProxyService.completeImagePayloads(of: payload.responses()).compactMap {
        Tensor<FloatType>(data: $0, using: [.zip, .fpzip])
      }
      let video = MediaSaver.isVideo(
        completeImages: tensors.count, hasAudio: record.hasAudio ?? false, configuration: record.configuration,
        model: record.model)
      for (index, tensor) in tensors.enumerated() {
        frames.append(
          Frame(
            code: record.groupCode, run: record.runIndex, index: index, count: tensors.count,
            seed: HistoryFixer.seed(of: index, run: record.seed, video: video), record: record, tensor: tensor))
      }
    }
    return frames
  }
}

extension HistoryVerifier {
  struct NodeKey: Hashable {
    let lineage: Int64
    let logicalTime: Int64
  }

  static func tensorIdsOfNodes(in database: OpaquePointer) -> [NodeKey: [Int64]] {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(database, "SELECT __pk0, __pk1, p FROM tensordata ORDER BY __pk2", -1, &statement, nil) == SQLITE_OK
    else { return [:] }
    defer { sqlite3_finalize(statement) }
    var result = [NodeKey: [Int64]]()
    while sqlite3_step(statement) == SQLITE_ROW {
      let size = Int(sqlite3_column_bytes(statement, 2))
      guard size > 8, let raw = sqlite3_column_blob(statement, 2) else { continue }
      let bytes = [UInt8](UnsafeBufferPointer(start: raw.assumingMemoryBound(to: UInt8.self), count: size))
      func u16(_ at: Int) -> Int { at + 1 < bytes.count ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : 0 }
      func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
      let table = u32(0)
      let vtable = table - Int(Int32(truncatingIfNeeded: u32(table)))
      let entry = 4 + 2 * 8
      guard entry + 2 <= u16(vtable), u16(vtable + entry) != 0 else { continue }
      let position = table + u16(vtable + entry)
      guard position + 8 <= bytes.count else { continue }
      var value: UInt64 = 0
      for index in 0..<8 { value |= UInt64(bytes[position + index]) << UInt64(8 * index) }
      let id = Int64(bitPattern: value)
      if id != 0 { result[NodeKey(lineage: sqlite3_column_int64(statement, 0), logicalTime: sqlite3_column_int64(statement, 1)), default: []].append(id) }
    }
    return result
  }
}

extension HistoryVerifier {

  static func lineageAliases(in database: OpaquePointer) -> [Int64: Int64] {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(database, "SELECT __pk0, p FROM textlineagenode", -1, &statement, nil) == SQLITE_OK else { return [:] }
    defer { sqlite3_finalize(statement) }
    var result = [Int64: Int64]()
    while sqlite3_step(statement) == SQLITE_ROW {
      let size = Int(sqlite3_column_bytes(statement, 1))
      guard size > 8, let raw = sqlite3_column_blob(statement, 1) else { continue }
      let bytes = [UInt8](UnsafeBufferPointer(start: raw.assumingMemoryBound(to: UInt8.self), count: size))
      func u16(_ at: Int) -> Int { at + 1 < bytes.count ? Int(bytes[at]) | Int(bytes[at + 1]) << 8 : 0 }
      func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
      let table = u32(0)
      let vtable = table - Int(Int32(truncatingIfNeeded: u32(table)))
      let entry = 4 + 2
      guard entry + 2 <= u16(vtable), u16(vtable + entry) != 0, table + u16(vtable + entry) + 8 <= bytes.count else { continue }
      var value: UInt64 = 0
      for index in 0..<8 { value |= UInt64(bytes[table + u16(vtable + entry) + index]) << UInt64(8 * index) }
      result[sqlite3_column_int64(statement, 0)] = Int64(bitPattern: value)
    }
    return result
  }
}

extension HistoryVerifier {

  static func node(lineage: Int64, logicalTime: Int64, holds fingerprint: Data, in database: OpaquePointer, path: String) -> Bool {
    let ids = tensorIdsOfNodes(in: database)[NodeKey(lineage: lineage, logicalTime: logicalTime)] ?? []
    guard !ids.isEmpty else { return false }
    var found = false
    DynamicGraph().openStore(path, flags: [.readOnly]) { store in
      for id in ids {
        guard let stored = store.read("tensor_history_\(id)", codec: [.fpzip, .zip]) else { continue }
        if Self.fingerprint(of: Tensor<FloatType>(from: stored)) == fingerprint { found = true }
      }
    }
    return found
  }
}

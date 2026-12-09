import Foundation

// MARK: - Hot-path Virtualized Disassembly Row

struct DisasmRow: Sendable, Identifiable {
    let idx: UInt64
    let seq: UInt32
    let opcode: UInt32
    let pc: UInt64
    let flags: UInt32
    let memAddr: UInt64
    let memSize: UInt32
    let moduleLoc: String
    let mnemonic: String
    let operands: String
    let annotation: String

    var id: UInt64 { idx }

    var isCall: Bool { (flags & (1 << 0)) != 0 }
    var isRet: Bool { (flags & (1 << 1)) != 0 }
    var isBranch: Bool { (flags & (1 << 2)) != 0 }
    var isMemRead: Bool { (flags & (1 << 3)) != 0 }
    var isMemWrite: Bool { (flags & (1 << 4)) != 0 }
    var isHle: Bool { (flags & (1 << 5)) != 0 }
    var isSvc: Bool { (flags & (1 << 6)) != 0 }
    var isIndirect: Bool { (flags & (1 << 7)) != 0 }
}

// MARK: - Session Info

struct ModuleItem: Codable, Sendable, Identifiable {
    let name: String
    let fullName: String
    let base: UInt64
    let size: UInt64

    var id: String { "\(name)@\(base)" }

    enum CodingKeys: String, CodingKey {
        case name, base, size
        case fullName = "full_name"
    }
}

struct AttachedElfItem: Codable, Sendable, Identifiable {
    let path: String
    let name: String
    let baseOverride: UInt64?

    var id: String { path }

    enum CodingKeys: String, CodingKey {
        case path, name
        case baseOverride = "base_override"
    }
}

struct TopBlItem: Codable, Sendable, Identifiable {
    let pc: UInt64
    let loc: String
    let count: Int

    var id: UInt64 { pc }
}

struct SessionInfo: Codable, Sendable {
    let path: String
    let totalInsns: Int
    let uniquePcs: Int
    let hasExt: Bool
    let extLen: Int
    let isArchive: Bool
    let level: String
    let archiveNote: String?
    let archiveBase: UInt64?
    let fallbackBase: UInt64
    let missingExtWarning: Bool
    let modules: [ModuleItem]
    let attachedElfs: [AttachedElfItem]
    let rodataSegmentCount: Int
    let topBl: [TopBlItem]

    enum CodingKeys: String, CodingKey {
        case path, level, modules
        case totalInsns = "total_insns"
        case uniquePcs = "unique_pcs"
        case hasExt = "has_ext"
        case extLen = "ext_len"
        case isArchive = "is_archive"
        case archiveNote = "archive_note"
        case archiveBase = "archive_base"
        case fallbackBase = "fallback_base"
        case missingExtWarning = "missing_ext_warning"
        case attachedElfs = "attached_elfs"
        case rodataSegmentCount = "rodata_segment_count"
        case topBl = "top_bl"
    }
}

// MARK: - Functions & External JNI/HLE

struct RegArgSample: Codable, Sendable {
    let name: String
    let value: UInt64
}

struct FuncItem: Codable, Sendable, Identifiable {
    let entryPc: UInt64
    let loc: String
    let moduleName: String?
    let moduleOffset: UInt64?
    let symbolName: String?
    let source: String
    let callCount: Int
    let totalInsns: Int
    let minInsns: Int
    let maxInsns: Int
    let pct: Double
    let firstIdx: Int
    let lastIdx: Int
    let spanBytes: UInt64
    let hasPrologue: Bool
    let cryptoTags: [String]
    let sampleArgs: [RegArgSample]
    let sampleRet: UInt64?

    var id: UInt64 { entryPc }

    enum CodingKeys: String, CodingKey {
        case loc, source, pct
        case entryPc = "entry_pc"
        case moduleName = "module_name"
        case moduleOffset = "module_offset"
        case symbolName = "symbol_name"
        case callCount = "call_count"
        case totalInsns = "total_insns"
        case minInsns = "min_insns"
        case maxInsns = "max_insns"
        case firstIdx = "first_idx"
        case lastIdx = "last_idx"
        case spanBytes = "span_bytes"
        case hasPrologue = "has_prologue"
        case cryptoTags = "crypto_tags"
        case sampleArgs = "sample_args"
        case sampleRet = "sample_ret"
    }
}

struct CallerLoc: Codable, Sendable, Identifiable {
    let pc: UInt64
    let loc: String
    var id: UInt64 { pc }
}

struct ExternalCallItem: Codable, Sendable, Identifiable {
    let name: String
    let kind: String // "jni" | "hle"
    let callCount: Int
    let firstIdx: Int
    let callers: [CallerLoc]

    var id: String { "\(kind):\(name)" }

    enum CodingKeys: String, CodingKey {
        case name, kind, callers
        case callCount = "call_count"
        case firstIdx = "first_idx"
    }
}

struct FuncsReport: Codable, Sendable {
    let scannedInsns: Int
    let totalIdentified: Int
    let loadedElfSymbols: Int
    let functions: [FuncItem]
    let externalCalls: [ExternalCallItem]

    enum CodingKeys: String, CodingKey {
        case functions
        case scannedInsns = "scanned_insns"
        case totalIdentified = "total_identified"
        case loadedElfSymbols = "loaded_elf_symbols"
        case externalCalls = "external_calls"
    }
}

// MARK: - CallTree / Flamegraph

struct CallTreeNodeItem: Codable, Sendable, Identifiable {
    let id: Int
    let targetPc: UInt64
    let callerPc: UInt64
    let loc: String
    let callerLoc: String?
    let startIdx: Int
    let endIdx: Int
    let insns: Int
    let depth: Int
    let pct: Double

    enum CodingKeys: String, CodingKey {
        case id, loc, insns, depth, pct
        case targetPc = "target_pc"
        case callerPc = "caller_pc"
        case callerLoc = "caller_loc"
        case startIdx = "start_idx"
        case endIdx = "end_idx"
    }
}

struct CallTreeReport: Codable, Sendable {
    let totalInsns: Int
    let nodes: [CallTreeNodeItem]

    enum CodingKeys: String, CodingKey {
        case nodes
        case totalInsns = "total_insns"
    }
}

// MARK: - Strings

struct StringHitItem: Codable, Sendable, Identifiable {
    let value: String
    let encoding: String
    let byteLen: Int
    let truncated: Bool
    let addr: UInt64
    let firstSeq: UInt32
    let lastSeq: UInt32
    let idx: Int
    let firstPc: UInt64
    let loc: String
    let source: String
    let hitCount: Int

    var id: String { "\(addr)-\(firstSeq)-\(value.prefix(24))" }

    enum CodingKeys: String, CodingKey {
        case value, encoding, truncated, addr, idx, loc, source
        case byteLen = "byte_len"
        case firstSeq = "first_seq"
        case lastSeq = "last_seq"
        case firstPc = "first_pc"
        case hitCount = "hit_count"
    }
}

struct StringsReport: Codable, Sendable {
    let count: Int
    let strings: [StringHitItem]
}

// MARK: - Crypto Scan

struct AddrRangeItem: Codable, Sendable, Identifiable {
    let addr: UInt64
    let len: Int
    var id: String { "\(addr)+\(len)" }
}

struct CryptoGroupItem: Codable, Sendable, Identifiable {
    let algorithm: String
    let startIdx: Int
    let endIdx: Int
    let firstPc: UInt64
    let loc: String
    let hitCount: Int
    let distinctConstants: [UInt32]
    let inputAddrs: [AddrRangeItem]
    let outputAddrs: [AddrRangeItem]

    var id: String { "\(algorithm)-\(startIdx)" }

    enum CodingKeys: String, CodingKey {
        case algorithm, loc
        case startIdx = "start_idx"
        case endIdx = "end_idx"
        case firstPc = "first_pc"
        case hitCount = "hit_count"
        case distinctConstants = "distinct_constants"
        case inputAddrs = "input_addrs"
        case outputAddrs = "output_addrs"
    }
}

struct CryptoReport: Codable, Sendable {
    let count: Int
    let groups: [CryptoGroupItem]
}

// MARK: - Search

struct SearchHitItem: Codable, Sendable, Identifiable {
    let idx: Int
    let seq: UInt32
    let pc: UInt64
    let loc: String
    let kind: String
    let addr: UInt64?
    let size: UInt64?
    let value: UInt64?
    let summary: String

    var id: String { "\(idx)-\(kind)-\(addr ?? 0)-\(summary.prefix(16))" }
}

struct SearchReport: Codable, Sendable {
    let cancelled: Bool
    let count: Int?
    let hits: [SearchHitItem]
}

// MARK: - Registers & Memory Snapshot

struct RegDiffItem: Codable, Sendable, Identifiable {
    let id: Int
    let name: String
    let pre: UInt64?
    let post: UInt64?
    let changed: Bool
}

struct RegsSnapshot: Codable, Sendable {
    let idx: Int
    let seq: UInt32
    let pc: UInt64
    let loc: String
    let postAvailable: Bool?
    let regs: [RegDiffItem]

    enum CodingKeys: String, CodingKey {
        case idx, seq, pc, loc, regs
        case postAvailable = "post_available"
    }
}

struct MemSnapshot: Codable, Sendable {
    let addr: UInt64
    let len: Int
    let idx: Int
    let seq: UInt32
    let known: Int
    let bytes: [UInt8?]
}

// MARK: - Taint & Decompile

struct TaintStepItem: Codable, Sendable, Identifiable {
    let idx: Int
    let seq: UInt32
    let pc: UInt64
    let loc: String
    let asm: String
    let kind: String
    let sources: [String]
    let dests: [String]
    let value: UInt64?

    var id: Int { idx }
}

struct TaintedRegItem: Codable, Sendable, Identifiable {
    let name: String
    let mask: UInt64
    var id: String { name }
}

struct TaintedMemItem: Codable, Sendable, Identifiable {
    let addr: UInt64
    let len: Int
    let mask: UInt64
    var id: String { "\(addr)+\(len)" }
}

struct TaintReportDTO: Codable, Sendable {
    let cancelled: Bool?
    let mode: String?
    let seedDesc: String?
    let anchorIdx: Int?
    let stopIdx: Int?
    let scannedInsns: Int?
    let totalMatchingSteps: Int?
    let hitIndices: [Int]?
    let steps: [TaintStepItem]?
    let taintedRegs: [TaintedRegItem]?
    let taintedMemRanges: [TaintedMemItem]?
    let originAnnotations: [String]?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case cancelled, mode, steps, error
        case seedDesc = "seed_desc"
        case anchorIdx = "anchor_idx"
        case stopIdx = "stop_idx"
        case scannedInsns = "scanned_insns"
        case totalMatchingSteps = "total_matching_steps"
        case hitIndices = "hit_indices"
        case taintedRegs = "tainted_regs"
        case taintedMemRanges = "tainted_mem_ranges"
        case originAnnotations = "origin_annotations"
    }
}

struct DecompileReportDTO: Codable, Sendable {
    let cancelled: Bool?
    let seedDesc: String?
    let anchorIdx: Int?
    let stopIdx: Int?
    let scannedInsns: Int?
    let sliceInsns: Int?
    let rawNodes: Int?
    let simplifiedNodes: Int?
    let outputLen: Int?
    let expectedOutput: UInt64?
    let evaluatedOutput: UInt64?
    let expectedOutputBytesHex: String?
    let evaluatedOutputBytesHex: String?
    let verified: Bool?
    let originAnnotations: [String]?
    let cCode: String?
    let smt2: String?
    let foldRodata: Bool?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case cancelled, verified, smt2, error
        case seedDesc = "seed_desc"
        case anchorIdx = "anchor_idx"
        case stopIdx = "stop_idx"
        case scannedInsns = "scanned_insns"
        case sliceInsns = "slice_insns"
        case rawNodes = "raw_nodes"
        case simplifiedNodes = "simplified_nodes"
        case outputLen = "output_len"
        case expectedOutput = "expected_output"
        case evaluatedOutput = "evaluated_output"
        case expectedOutputBytesHex = "expected_output_bytes_hex"
        case evaluatedOutputBytesHex = "evaluated_output_bytes_hex"
        case originAnnotations = "origin_annotations"
        case cCode = "c_code"
        case foldRodata = "fold_rodata"
    }
}

// MARK: - Bookmarks

struct TraceBookmark: Identifiable, Hashable, Sendable {
    let id = UUID()
    let idx: Int
    let pc: UInt64
    let loc: String
    var note: String
}

struct FfiErrorEnvelope: Codable {
    let error: String?
}

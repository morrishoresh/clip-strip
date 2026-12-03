import Foundation

/// The two forks of a .textClipping file as Finder writes them when pasting text: the data fork is a binary plist
/// {"UTI-Data": {<type>: <text>}}, and the resource fork repeats the data as a classic resource plus a 'drag'
/// resource listing it.
struct TextClipping {
    let dataFork: Data
    let resourceFork: Data

    /// RTF when there is some, otherwise UTF-8 plain text; Finder keeps just one of them.
    init?(rtf: Data?, plainText: String?) {
        let uti: String
        let resourceType: String
        let data: Data
        if let rtf {
            (uti, resourceType, data) = ("public.rtf", "RTF ", rtf)
        } else if let utf8 = plainText?.data(using: .utf8) {
            (uti, resourceType, data) = ("public.utf8-plain-text", "utf8", utf8)
        } else {
            return nil
        }
        // Finder stores the text as a plist string; RTF is 7-bit text too.
        let value: Any = String(data: data, encoding: .utf8) ?? data
        guard let plist = try? PropertyListSerialization.data(
            fromPropertyList: ["UTI-Data": [uti: value]], format: .binary, options: 0) else { return nil }
        dataFork = plist
        resourceFork = Self.resourceFork(type: resourceType, data: data)
    }

    /// Resource fork with `data` as resource <type> 256 and a 'drag' resource 128 that lists it.
    private static func resourceFork(type: String, data: Data) -> Data {
        let typeCode = Data(type.utf8)
        let dataID: UInt16 = 256
        let dragID: UInt16 = 128

        // 'drag': version 1, 8 reserved bytes, entry count, then per entry: type, ID, 8 reserved bytes.
        var drag = Data()
        drag.appendBE(UInt32(1))
        drag.append(Data(count: 8))
        drag.appendBE(UInt32(1))
        drag.append(typeCode)
        drag.appendBE(UInt32(dataID))
        drag.append(Data(count: 8))

        // Data area: each resource as length + bytes.
        var dataArea = Data()
        dataArea.appendBE(UInt32(data.count))
        dataArea.append(data)
        let dragOffset = dataArea.count
        dataArea.appendBE(UInt32(drag.count))
        dataArea.append(drag)

        let dataOffset: UInt32 = 256
        let mapLength: UInt32 = 70
        let mapOffset = dataOffset + UInt32(dataArea.count)

        var header = Data()
        header.appendBE(dataOffset)
        header.appendBE(mapOffset)
        header.appendBE(UInt32(dataArea.count))
        header.appendBE(mapLength)

        var map = header
        map.append(Data(count: 4 + 2 + 2))  // next-map handle, file reference, attributes
        map.appendBE(UInt16(28))  // type list offset
        map.appendBE(UInt16(mapLength))  // name list offset: no names, so the end of the map
        map.appendBE(UInt16(2 - 1))  // type count minus one
        // Type list entries: type, resource count minus one, offset of its reference list from the type list.
        map.append(typeCode)
        map.appendBE(UInt16(0))
        map.appendBE(UInt16(2 + 8 + 8))
        map.append(Data("drag".utf8))
        map.appendBE(UInt16(0))
        map.appendBE(UInt16(2 + 8 + 8 + 12))
        // Reference list entries: ID, name offset (none), attributes, 24-bit data offset, handle.
        for (id, offset) in [(dataID, 0), (dragID, dragOffset)] {
            map.appendBE(id)
            map.appendBE(UInt16(0xFFFF))
            map.appendBE(UInt32(offset))  // attributes byte 0, then the 24-bit offset
            map.append(Data(count: 4))
        }

        var fork = header
        fork.append(Data(count: Int(dataOffset) - header.count))
        fork.append(dataArea)
        fork.append(map)
        return fork
    }
}

private extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

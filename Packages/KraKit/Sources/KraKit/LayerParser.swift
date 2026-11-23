import AEXML
import Foundation

extension KraArchive {
    /// Layer tree from maindoc.xml, top of stack first.
    public func layers() throws -> [Layer] {
        let doc = try AEXMLDocument(xml: try data(at: "maindoc.xml"))
        return parseLayers(doc.root["IMAGE"]["layers"])
    }
}

/// Skips layers it can't read (unknown kind, bad attributes).
private func parseLayers(_ list: AEXMLElement) -> [Layer] {
    list.children.compactMap { el in
        let parsedAttributes = el.attributes
        guard el.name == "layer",
              let id = parsedAttributes["uuid"].flatMap({ UUID(uuidString: $0.trimmingCharacters(in: ["{", "}"])) }),
              let kind = parsedAttributes["nodetype"].flatMap(Layer.Kind.init(rawValue:)),
              let opacity = parsedAttributes["opacity"].flatMap(UInt8.init)
        else { return nil }

        return Layer(
            id: id,
            name: parsedAttributes["name"] ?? "",
            visible: parsedAttributes["visible"] == "1",
            kind: kind,
            opacity: opacity,
            selected: parsedAttributes["selected"] == "true",
            children: kind == .group ? parseLayers(el["layers"]) : nil
        )
    }
}

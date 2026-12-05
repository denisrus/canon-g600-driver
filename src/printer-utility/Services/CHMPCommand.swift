import Foundation

/// XML namespaces of Canon's IVEC command documents.
enum CHMPNamespace {
  static let common = "http://www.canon.com/ns/cmd/2008/07/common/"
  static let vendor = "http://www.canon.com/ns/cmd/2008/07/canon/"
}

/// Encodes CHMP command documents and decodes the printer's responses.
///
/// Field keys map onto the document as follows:
/// - `name` becomes `<ivec:name>` in the parameter set.
/// - `group.name` becomes `<ivec:name>` inside one shared `<ivec:group>` element.
/// - `setregistration.<id>.<sign>` becomes `<ivec:item sign="…">` inside `<ivec:setregistration id="…">`.
/// - `vcn:name` keeps its vendor prefix, and `resetink` becomes `<vcn:type id="ink"><vcn:resetink>`.
enum CHMPCommand {
  static func encode(_ operation: String, service: String, fields: [String: String]) -> Data {
    let root = XMLElement(name: "cmd")
    root.addNamespace(namespace("ivec", CHMPNamespace.common))
    root.addNamespace(namespace("vcn", CHMPNamespace.vendor))
    let contents = XMLElement(name: "ivec:contents")
    contents.addChild(element("operation", operation))
    contents.addChild(parameterSet(operation, service: service, fields: fields))
    root.addChild(contents)
    return Data(("<?xml version=\"1.0\" encoding=\"utf-8\"?>" + root.xmlString).utf8)
  }

  /// Validates a response to `operation` and returns its accepted parameter set.
  static func decode(_ data: Data, operation: String, service: String) throws -> XMLElement {
    let contents = try responseContents(data)
    let parameters = try responseParameters(contents, operation: operation, service: service)
    let responses = parameters.elements(forLocalName: "response", uri: CHMPNamespace.common)
    guard responses.count == 1, responses[0].stringValue == "OK" else {
      let detail =
        parameters.elements(forLocalName: "response_detail", uri: CHMPNamespace.common).first?.stringValue ?? ""
      throw SettingsFailure(message: "The printer did not accept \(operation) (\(detail)).", detail: detail)
    }
    return parameters
  }

  // MARK: - Encoding

  private static func element(_ name: String, _ value: String) -> XMLElement {
    XMLElement(name: "ivec:" + name, stringValue: value)
  }

  private static func attribute(_ name: String, _ value: String) -> XMLNode {
    XMLNode.attribute(withName: name, stringValue: value) as! XMLNode
  }

  private static func namespace(_ name: String, _ uri: String) -> XMLNode {
    XMLNode.namespace(withName: name, stringValue: uri) as! XMLNode
  }

  private static func parameterSet(_ operation: String, service: String, fields: [String: String]) -> XMLElement {
    let parameters = XMLElement(name: "ivec:param_set")
    parameters.addAttribute(attribute("servicetype", service))
    // A vendor command names its sub-operation before any other field.
    let isVendorCommand = operation == "VendorCmd"
    if isVendorCommand, let selector = fields["vcn:ijoperation"] {
      parameters.addChild(XMLElement(name: "vcn:ijoperation", stringValue: selector))
    }
    var groups: [String: XMLElement] = [:]
    for key in fields.keys.sorted() where !(isVendorCommand && key == "vcn:ijoperation") {
      let path = key.components(separatedBy: ".")
      let parent = path.count > 1 ? group(for: path, in: parameters, groups: &groups) : parameters
      addField(key, value: fields[key]!, path: path, parent: parent, parameters: parameters)
    }
    return parameters
  }

  /// Returns the group element for a dotted key, adding it on first use. Registration groups are
  /// distinguished by their `id`.
  private static func group(for path: [String], in parameters: XMLElement, groups: inout [String: XMLElement])
    -> XMLElement
  {
    let name = path[0]
    let isRegistration = name == "setregistration"
    let identity = isRegistration ? "\(name).\(path[1])" : name
    if let existing = groups[identity] {
      return existing
    }
    let group = element(name, "")
    if isRegistration {
      group.addAttribute(attribute("id", path[1]))
    }
    parameters.addChild(group)
    groups[identity] = group
    return group
  }

  private static func addField(
    _ key: String, value: String, path: [String], parent: XMLElement, parameters: XMLElement
  ) {
    if key.hasPrefix("vcn:") {
      parent.addChild(XMLElement(name: key, stringValue: value))
    } else if key.hasPrefix("setregistration.") {
      let item = element("item", value)
      item.addAttribute(attribute("sign", path.last!))
      parent.addChild(item)
    } else if key == "resetink" {
      let type = XMLElement(name: "vcn:type")
      type.addAttribute(attribute("id", "ink"))
      type.addChild(XMLElement(name: "vcn:resetink", stringValue: value))
      parameters.addChild(type)
    } else {
      parent.addChild(element(path.last!, value))
    }
  }

  // MARK: - Decoding

  /// Parses the document without DTDs or entities and returns its single `contents` element.
  private static func responseContents(_ data: Data) throws -> XMLElement {
    guard let text = String(data: data, encoding: .utf8),
      text.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil,
      text.range(of: "<!ENTITY", options: .caseInsensitive) == nil,
      let document = try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever),
      let root = document.rootElement(), root.name == "cmd"
    else {
      throw SettingsFailure(message: "Invalid XML in the printer response.")
    }
    let contents = root.elements(forLocalName: "contents", uri: CHMPNamespace.common)
    guard contents.count == 1 else {
      throw SettingsFailure(message: "Missing printer response contents.")
    }
    return contents[0]
  }

  /// Returns the parameter set, checking that it answers `operation` for `service`.
  private static func responseParameters(_ contents: XMLElement, operation: String, service: String) throws
    -> XMLElement
  {
    let operations = contents.elements(forLocalName: "operation", uri: CHMPNamespace.common)
    let parameters = contents.elements(forLocalName: "param_set", uri: CHMPNamespace.common)
    guard operations.count == 1, operations[0].stringValue == operation + "Response",
      parameters.count == 1,
      parameters[0].attribute(forName: "servicetype")?.stringValue == service
    else {
      throw SettingsFailure(message: "The printer returned a response for a different operation.")
    }
    return parameters[0]
  }
}

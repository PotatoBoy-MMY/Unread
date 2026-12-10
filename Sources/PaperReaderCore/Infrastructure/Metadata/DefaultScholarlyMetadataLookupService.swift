//
//  DefaultScholarlyMetadataLookupService.swift
//  PaperReaderCore
//
//  作用：实现 ScholarlyMetadataLookupService，通过 arXiv Atom XML、CrossRef REST API 与 OpenAlex API 免费拉取规范学术题录及 OA PDF 链接。
//  运行：由 AppContainer 注入至元数据补全与 URL/DOI/arXiv 一键导入用例。
//  输入：arXiv ID / URL、DOI / doi.org 链接或论文标题字符串。
//  输出：规范化的 ScholarlyMetadataMatch，或无结果时返回 nil。
//  注意事项：自动清理摘要中的 JATS/XML 标签并还原 OpenAlex inverted index 摘要；网络失败按序优雅回退其他数据源。
//

import Foundation

public struct DefaultScholarlyMetadataLookupService: ScholarlyMetadataLookupService {
    private let urlSession: URLSession
    private static let requestTimeout: TimeInterval = 9

    public init(urlSession: URLSession = .shared) {
        self.urlSession = urlSession
    }

    public func lookup(identifierOrTitle: String) async throws -> ScholarlyMetadataMatch? {
        let query = identifierOrTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return nil
        }

        if let doi = Self.extractDOI(from: query) {
            if let arXivID = Self.extractArXivID(from: doi),
               let match = try? await fetchArXiv(id: arXivID) {
                return match
            }
            try Task.checkCancellation()
            if let match = try? await fetchCrossRefByDOI(doi) {
                return match
            }
            try Task.checkCancellation()
            return try await fetchOpenAlexByDOI(doi)
        }

        if let arXivID = Self.extractArXivID(from: query) {
            return try await fetchArXiv(id: arXivID)
        }

        guard let title = PaperTitleResolver.trustedCandidate(query) else { return nil }
        if let openAlexTitleMatch = try? await searchOpenAlexByTitle(title) {
            return openAlexTitleMatch
        }

        try Task.checkCancellation()
        return try await searchCrossRefByTitle(title)
    }

    // MARK: - Identifier Parsing

    static func extractArXivID(from input: String) -> String? {
        ScholarlyIdentifier.arXivID(in: input)
    }

    static func extractDOI(from input: String) -> String? {
        ScholarlyIdentifier.doi(in: input)
    }

    // MARK: - arXiv

    private func fetchArXiv(id: String) async throws -> ScholarlyMetadataMatch? {
        guard var components = URLComponents(string: "https://export.arxiv.org/api/query") else {
            return nil
        }
        components.queryItems = [URLQueryItem(name: "id_list", value: id)]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = Self.requestTimeout

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }

        let parser = ArXivAtomParser()
        guard let entry = parser.parse(data: data),
              let title = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, title.lowercased() != "error" else {
            return nil
        }

        let pdfURL = entry.pdfURL ?? URL(string: "https://arxiv.org/pdf/\(id).pdf")
        var tags = entry.categories
        let arXivTag = "arXiv:\(id)"
        if !tags.contains(arXivTag) {
            tags.insert(arXivTag, at: 0)
        }

        return ScholarlyMetadataMatch(
            metadata: PaperMetadata(
                title: normalizedSingleLine(title),
                authors: entry.authors,
                year: entry.year,
                venue: entry.journalRef ?? "arXiv",
                doi: entry.doi,
                abstract: entry.summary.map(normalizedWhitespace),
                tags: tags
            ),
            pdfURL: pdfURL,
            sourceName: "arXiv"
        )
    }

    // MARK: - CrossRef

    private func fetchCrossRefByDOI(_ doi: String) async throws -> ScholarlyMetadataMatch? {
        let encoded = doi.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi
        guard let url = URL(string: "https://api.crossref.org/works/\(encoded)") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = Self.requestTimeout

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        let decoded = try JSONDecoder().decode(CrossRefSingleResponse.self, from: data)
        return convertCrossRefWork(decoded.message)
    }

    private func searchCrossRefByTitle(_ title: String) async throws -> ScholarlyMetadataMatch? {
        guard var components = URLComponents(string: "https://api.crossref.org/works") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "query.title", value: title),
            URLQueryItem(name: "rows", value: "5")
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = Self.requestTimeout

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        let decoded = try JSONDecoder().decode(CrossRefListResponse.self, from: data)
        return Self.bestTitleMatch(for: title, among: decoded.message.items.prefix(5).compactMap(convertCrossRefWork))
    }

    private func convertCrossRefWork(_ work: CrossRefWork) -> ScholarlyMetadataMatch? {
        guard let title = work.title?.first?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        let authors = (work.author ?? []).compactMap { author -> String? in
            let parts = [author.given, author.family].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
        let year = work.published?.dateParts?.first?.first ?? work.created?.dateParts?.first?.first
        let venue = work.containerTitle?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let abstract = work.abstract.map(stripXMLTags).map(normalizedWhitespace)
        let pdfLink = work.link?.first(where: { ($0.contentType ?? "").lowercased().contains("pdf") })?.URL.flatMap(URL.init(string:))

        return ScholarlyMetadataMatch(
            metadata: PaperMetadata(
                title: normalizedSingleLine(title),
                authors: authors,
                year: year,
                venue: venue?.isEmpty == true ? nil : venue,
                doi: work.DOI,
                abstract: abstract?.isEmpty == true ? nil : abstract,
                tags: Array((work.subject ?? []).prefix(4))
            ),
            pdfURL: pdfLink,
            sourceName: "CrossRef"
        )
    }

    // MARK: - OpenAlex

    private func fetchOpenAlexByDOI(_ doi: String) async throws -> ScholarlyMetadataMatch? {
        let encoded = "https://doi.org/\(doi)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? doi
        guard let url = URL(string: "https://api.openalex.org/works/\(encoded)") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = Self.requestTimeout

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        let work = try JSONDecoder().decode(OpenAlexWork.self, from: data)
        return convertOpenAlexWork(work)
    }

    private func searchOpenAlexByTitle(_ title: String) async throws -> ScholarlyMetadataMatch? {
        guard var components = URLComponents(string: "https://api.openalex.org/works") else {
            return nil
        }
        components.queryItems = [
            URLQueryItem(name: "filter", value: "title.search:\(title)"),
            URLQueryItem(name: "per_page", value: "5")
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue(AppBranding.userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = Self.requestTimeout

        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        let decoded = try JSONDecoder().decode(OpenAlexListResponse.self, from: data)
        return Self.bestTitleMatch(for: title, among: decoded.results.prefix(5).compactMap(convertOpenAlexWork))
    }

    static func bestTitleMatch(for query: String, among matches: [ScholarlyMetadataMatch]) -> ScholarlyMetadataMatch? {
        var best: (match: ScholarlyMetadataMatch, similarity: Double)?
        for match in matches {
            guard let title = match.metadata.title else { continue }
            let similarity = titleSimilarity(query, title)
            if similarity >= 0.78, similarity > (best?.similarity ?? 0) {
                best = (match, similarity)
            }
        }
        return best?.match
    }

    static func titleSimilarity(_ lhs: String, _ rhs: String) -> Double {
        PaperTitleResolver.titleSimilarity(lhs, rhs)
    }

    private func convertOpenAlexWork(_ work: OpenAlexWork) -> ScholarlyMetadataMatch? {
        guard let title = work.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return nil
        }
        let authors = (work.authorships ?? []).compactMap { $0.author?.displayName }
        let doi = work.doi?
            .replacingOccurrences(of: "https://doi.org/", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "http://doi.org/", with: "", options: .caseInsensitive)
        let venue = work.primaryLocation?.source?.displayName
        let pdfURL = (work.bestOaLocation?.pdfUrl ?? work.primaryLocation?.pdfUrl).flatMap(URL.init(string:))
        let abstract = work.abstractInvertedIndex.flatMap(reconstructOpenAlexAbstract)
        let tags = (work.concepts ?? [])
            .filter { ($0.score ?? 0) >= 0.4 }
            .prefix(4)
            .compactMap(\.displayName)

        return ScholarlyMetadataMatch(
            metadata: PaperMetadata(
                title: normalizedSingleLine(title),
                authors: authors,
                year: work.publicationYear,
                venue: venue,
                doi: doi,
                abstract: abstract,
                tags: Array(tags)
            ),
            pdfURL: pdfURL,
            sourceName: "OpenAlex"
        )
    }

    private func reconstructOpenAlexAbstract(_ invertedIndex: [String: [Int]]) -> String? {
        var indexedWords: [(Int, String)] = []
        for (word, positions) in invertedIndex {
            for pos in positions {
                indexedWords.append((pos, word))
            }
        }
        guard !indexedWords.isEmpty else { return nil }
        indexedWords.sort { $0.0 < $1.0 }
        let text = indexedWords.map(\.1).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func stripXMLTags(_ input: String) -> String {
        input.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
    }

    private func normalizedSingleLine(_ input: String) -> String {
        input.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedWhitespace(_ input: String) -> String {
        input.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - arXiv Atom XML Parser

private struct ArXivEntry {
    var title: String?
    var summary: String?
    var authors: [String] = []
    var categories: [String] = []
    var year: Int?
    var doi: String?
    var journalRef: String?
    var pdfURL: URL?
}

private final class ArXivAtomParser: NSObject, XMLParserDelegate {
    private var insideEntry = false
    private var insideAuthor = false
    private var currentElement = ""
    private var buffer = ""
    private var entry: ArXivEntry?

    func parse(data: Data) -> ArXivEntry? {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return entry
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        currentElement = elementName
        buffer = ""
        if elementName == "entry" {
            insideEntry = true
            entry = ArXivEntry()
        } else if insideEntry && elementName == "author" {
            insideAuthor = true
        } else if insideEntry && elementName == "category", let term = attributeDict["term"] {
            entry?.categories.append(term)
        } else if insideEntry && elementName == "link",
                  attributeDict["title"] == "pdf" || attributeDict["type"] == "application/pdf",
                  let href = attributeDict["href"],
                  let url = URL(string: href) {
            entry?.pdfURL = url
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard insideEntry else { return }
        let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "title":
            if !trimmed.isEmpty { entry?.title = trimmed }
        case "summary":
            if !trimmed.isEmpty { entry?.summary = trimmed }
        case "name":
            if insideAuthor && !trimmed.isEmpty { entry?.authors.append(trimmed) }
        case "published":
            if trimmed.count >= 4, let y = Int(trimmed.prefix(4)) {
                entry?.year = y
            }
        case "arxiv:doi", "doi":
            if !trimmed.isEmpty { entry?.doi = trimmed }
        case "arxiv:journal_ref", "journal_ref":
            if !trimmed.isEmpty { entry?.journalRef = trimmed }
        case "author":
            insideAuthor = false
        case "entry":
            insideEntry = false
        default:
            break
        }
        buffer = ""
    }
}

// MARK: - CrossRef & OpenAlex Decodable Models

private struct CrossRefSingleResponse: Decodable {
    let message: CrossRefWork
}

private struct CrossRefListResponse: Decodable {
    let message: CrossRefListMessage
}

private struct CrossRefListMessage: Decodable {
    let items: [CrossRefWork]
}

private struct CrossRefWork: Decodable {
    let DOI: String?
    let title: [String]?
    let author: [CrossRefAuthor]?
    let containerTitle: [String]?
    let abstract: String?
    let subject: [String]?
    let published: CrossRefDateParts?
    let created: CrossRefDateParts?
    let link: [CrossRefLink]?

    enum CodingKeys: String, CodingKey {
        case DOI
        case title
        case author
        case containerTitle = "container-title"
        case abstract
        case subject
        case published
        case created
        case link
    }
}

private struct CrossRefAuthor: Decodable {
    let given: String?
    let family: String?
}

private struct CrossRefDateParts: Decodable {
    let dateParts: [[Int]]?

    enum CodingKeys: String, CodingKey {
        case dateParts = "date-parts"
    }
}

private struct CrossRefLink: Decodable {
    let URL: String?
    let contentType: String?

    enum CodingKeys: String, CodingKey {
        case URL
        case contentType = "content-type"
    }
}

private struct OpenAlexListResponse: Decodable {
    let results: [OpenAlexWork]
}

private struct OpenAlexWork: Decodable {
    let title: String?
    let doi: String?
    let publicationYear: Int?
    let authorships: [OpenAlexAuthorship]?
    let primaryLocation: OpenAlexLocation?
    let bestOaLocation: OpenAlexLocation?
    let abstractInvertedIndex: [String: [Int]]?
    let concepts: [OpenAlexConcept]?

    enum CodingKeys: String, CodingKey {
        case title
        case doi
        case publicationYear = "publication_year"
        case authorships
        case primaryLocation = "primary_location"
        case bestOaLocation = "best_oa_location"
        case abstractInvertedIndex = "abstract_inverted_index"
        case concepts
    }
}

private struct OpenAlexAuthorship: Decodable {
    let author: OpenAlexAuthor?
}

private struct OpenAlexAuthor: Decodable {
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
    }
}

private struct OpenAlexLocation: Decodable {
    let pdfUrl: String?
    let source: OpenAlexSource?

    enum CodingKeys: String, CodingKey {
        case pdfUrl = "pdf_url"
        case source
    }
}

private struct OpenAlexSource: Decodable {
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
    }
}

private struct OpenAlexConcept: Decodable {
    let displayName: String?
    let score: Double?

    enum CodingKeys: String, CodingKey {
        case displayName = "display_name"
        case score
    }
}

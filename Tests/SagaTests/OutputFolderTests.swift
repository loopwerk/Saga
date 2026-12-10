import Foundation
@testable import Saga
import SagaPathKit
import XCTest

/// `register(outputFolder:)` — publishing a folder of content under a
/// different name than it has on disk.
///
/// The generalization of ``I18NConfig/localizedOutputFolders``, which already
/// maps a content folder to a different output folder but only per locale.
final class OutputFolderTests: XCTestCase, @unchecked Sendable {
  private func mockIO(
    files: [Path],
    writing writtenPages: @escaping @Sendable (WrittenPage) -> Void
  ) -> FileIO {
    var mock = FileIO.mock
    mock.findFiles = { _ in files }
    mock.write = { destination, content in
      writtenPages(.init(destination: destination, content: content))
    }
    return mock
  }

  /// Items, the list page and the tag pages all move together. The item
  /// writer takes its destination from the item's source path and the other
  /// writers take theirs from the step's output prefix, so a step that moved
  /// only one of them would publish an index that 404s on every link in it.
  func testOutputFolderMovesItemsAndListPages() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md", "articles/world.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: TaggedMetadata.self,
        readers: [.mock(frontmatter: ["tags": "swift"])],
        writers: [
          .itemWriter { context in context.item.body },
          .listWriter({ context in context.items.map(\.body).joined() }, output: "index.html"),
          .tagWriter({ context in context.key }, tags: \.metadata.tags),
        ]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string).sorted()
    XCTAssertEqual(written, [
      "root/output/writing/hello/index.html",
      "root/output/writing/index.html",
      "root/output/writing/tag/swift/index.html",
      "root/output/writing/world/index.html",
    ])
  }

  /// Omitting it changes nothing. The parameter has to be free to ignore.
  func testAbsentOutputFolderPublishesUnderTheContentFolder() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertEqual(written, ["root/output/articles/hello/index.html"])
  }

  /// The item keeps knowing where it came from. Anything that reports on
  /// content — a link back to the source, an audit — reads `relativeSource`,
  /// and publishing elsewhere must not disturb it.
  func testSourcePathsAreUntouched() async throws {
    let mock = mockIO(files: ["articles/hello.md"]) { _ in }

    let saga = try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    XCTAssertEqual(saga.allItems.count, 1)
    XCTAssertEqual(saga.allItems[0].relativeSource, "articles/hello.md")
    XCTAssertEqual(saga.allItems[0].relativeDestination, "writing/hello/index.html")
    XCTAssertEqual(saga.allItems[0].url, "/writing/hello/")
  }

  /// Publishing at the output root, which is what an empty path asks for.
  func testOutputFolderCanBeTheRoot() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertEqual(written, ["root/output/hello/index.html"])
  }

  /// A nested folder name, so that the prefix is more than one component.
  func testOutputFolderMayBeNested() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .register(
        folder: "articles",
        outputFolder: "u/2f4mkqx",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: [:])],
        writers: [
          .itemWriter { context in context.item.body },
          .listWriter({ context in context.items.map(\.body).joined() }, output: "index.html"),
        ]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string).sorted()
    XCTAssertEqual(written, [
      "root/output/u/2f4mkqx/hello/index.html",
      "root/output/u/2f4mkqx/index.html",
    ])
  }

  /// With i18n on, the locale prefix still applies — it is where the site
  /// puts a locale, and `outputFolder` only says what the folder is called.
  func testOutputFolderComposesWithLocalePrefixes() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["en/articles/hello.md", "nl/articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(locales: ["en", "nl"], defaultLocale: "en")
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: ["date": "2025-01-01"])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertTrue(written.contains("root/output/writing/hello/index.html"))
    XCTAssertTrue(written.contains("root/output/nl/writing/hello/index.html"))
  }

  /// When both name the same folder, the explicit parameter wins. The
  /// alternative — merging them — has no reading that is one sentence long.
  func testOutputFolderWinsOverLocalizedOutputFolders() async throws {
    let queue = DispatchQueue(label: "writtenPages", attributes: .concurrent)
    nonisolated(unsafe) var writtenPages: [WrittenPage] = []

    let mock = mockIO(files: ["en/articles/hello.md", "nl/articles/hello.md"]) { page in
      queue.sync(flags: .barrier) { writtenPages.append(page) }
    }

    try await Saga(input: "input", output: "output", fileIO: mock)
      .i18n(
        locales: ["en", "nl"],
        defaultLocale: "en",
        localizedOutputFolders: ["articles": ["nl": "artikelen"]]
      )
      .register(
        folder: "articles",
        outputFolder: "writing",
        metadata: EmptyMetadata.self,
        readers: [.mock(frontmatter: ["date": "2025-01-01"])],
        writers: [.itemWriter { context in context.item.body }]
      )
      .run()

    let written = queue.sync { writtenPages }.map(\.destination.string)
    XCTAssertTrue(written.contains("root/output/writing/hello/index.html"))
    XCTAssertTrue(written.contains("root/output/nl/writing/hello/index.html"))
    XCTAssertFalse(written.contains(where: { $0.contains("artikelen") }))
  }
}

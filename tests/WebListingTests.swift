import Foundation

func expect<T: Equatable>(_ value: T, _ expected: T, _ message: String) {
    if value != expected {
        print("FAIL \(message)\n  got      \(value)\n  expected \(expected)")
        exit(1)
    }
}

func names(_ html: String, _ base: String) -> [String] {
    WebListing.entries(html: Data(html.utf8), base: URL(string: base)!).map { $0.name + ($0.folder ? "/" : "") }
}

@main struct WebListingTests {
    static func main() {
        // Apache
        let apache = """
        <!DOCTYPE HTML><html><head><title>Index of /pub</title><style>a > b { }</style><script>var x = '<a href="no">';</script></head><body>
        <!-- <a href="hidden.txt">hidden</a> -->
        <a href="?C=N;O=D">Name</a> <A HREF="/">Parent Directory</A> <a href="../">Up</a> <a href="./">.</a> <a href="#top">Top</a>
        <a href="a%20b.txt">a b.txt</a> <a class=x href='c&amp;d.txt'>c</a><a href=plain.bin>p</a><a
          data-x="1 > 0" href = "sub/">sub/</a><img src="x.png"><a name="anchor">n</a>
        <a href="/pub/%E5%86%99%E7%9C%9F/">p</a><a href="http://example.com/pub/full.iso">f</a><a href="a%20b.txt">again</a>
        <a href="http://other.example/pub/x">o</a><a href="https://example.com/pub/x">o</a><a href="sub/deep.txt">d</a><a href="mailto:a@b">m</a>
        <a href="caf&#233;.txt">c</a><a href="x&#x26;y">x</a><a href="file.txt#part">y</a><a href="..%2F">z</a>
        """
        expect(names(apache, "http://example.com/pub/"),
               ["a b.txt", "c&d.txt", "plain.bin", "sub/", "写真/", "full.iso", "café.txt", "x&y", "file.txt"], "Apache")
        expect(names("<a href=\"a.txt\">", "http://example.com:8080/"), ["a.txt"], "a page that ends early")
        expect(names("<a href=\"a.txt", "http://example.com/"), ["a.txt"], "a page that ends in a tag")
        expect(names("<", "http://example.com/") + names("<a", "http://example.com/") + names("<a href", "http://example.com/") + names("<a href=", "http://example.com/"), [], "cut off")
        expect(names("<a href=\"x/y.txt\"><a href=\"/a b/z.txt\">", "http://example.com/a%20b/"), ["z.txt"], "a folder with a space")
        expect(WebListing.entry(link: "a%20b/", base: URL(string: "http://example.com/x/")!)?.address, "http://example.com/x/a%20b/", "address")
        expect(WebListing.decodeEntities("a&b &amp;&unknown; &#0x; &#99999999; &quot;"), "a&b &&unknown; &#0x; &#99999999; \"", "entities")

        for (input, identifier) in ["nasa": "nasa", " https://archive.org/details/nasa ": "nasa", "https://archive.org/details/nasa/x.mp4?a=b": "nasa",
                                    "http://www.archive.org/download/A_b-1.2/x": "A_b-1.2", "https://example.com/details/nasa": nil,
                                    "https://archive.org/": nil, "": nil, "two words": nil, "a/b": nil, "..": nil] as [String: String?] {
            expect(InternetArchive.identifier(input), identifier, "identifier of \(input)")
        }
        let files: [[String: Any]] = [
            ["name": "a.jpg", "size": "12", "mtime": "1245274910"], ["name": "disc 1/01 #x.flac", "size": "5", "mtime": "10"],
            ["name": "disc 1/art/cover.jpg", "mtime": "20"], ["name": "nasa_files.xml"], ["size": "3"],
        ]
        let top = InternetArchive.entries(files: files, identifier: "nasa", folder: "")
        expect(top.map(\.address), ["https://archive.org/download/nasa/a.jpg", "https://archive.org/download/nasa/disc%201/", "https://archive.org/download/nasa/nasa_files.xml"], "top folder")
        expect(top.map(\.size), [12, 0, nil], "sizes")
        expect(top[1].date, Date(timeIntervalSince1970: 20), "the date of a folder is that of its newest file")
        let place = InternetArchive.split(folderAddress: top[1].address)!
        expect([place.identifier, place.folder], ["nasa", "disc 1/"], "address of a folder")
        expect(InternetArchive.entries(files: files, identifier: "nasa", folder: place.folder).map(\.address),
               ["https://archive.org/download/nasa/disc%201/01%20%23x.flac", "https://archive.org/download/nasa/disc%201/art/"], "sub folder")
        expect(InternetArchive.entries(items: [["identifier": "x1", "title": "AC/DC"], ["identifier": "x2"], ["title": "no"]]).map(\.name), ["AC-DC (x1)", "x2"], "collection")
        print("WebListingTests: ok")
    }
}

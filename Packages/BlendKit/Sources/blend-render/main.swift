import BlendKit
import Foundation
import ImageIO
import KraKit

// renders a .kra through BlendKit to a PNG, for blend-parity
let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: blend-render FILE.kra OUT.png\n".utf8))
    exit(2)
}
guard let image = try KraArchive(url: URL(filePath: arguments[1])).render(),
      let destination = CGImageDestinationCreateWithURL(URL(filePath: arguments[2]) as CFURL,
                                                        "public.png" as CFString, 1, nil)
else { exit(1) }
CGImageDestinationAddImage(destination, image, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)

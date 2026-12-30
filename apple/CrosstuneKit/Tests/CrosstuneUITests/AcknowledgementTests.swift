import Foundation
import Testing

@testable import CrosstuneUI

struct AcknowledgementTests {
    @Test func everyShippedPackageHasALicenseText() throws {
        let packages = try Acknowledgement.load()
        #expect(packages.isEmpty == false)
        for package in packages {
            #expect(package.licenseParagraphs.isEmpty == false, "\(package.name)")
        }
    }

    @Test func readsTheLicenseThenTheNotice() throws {
        let json = """
            {
              "packages": [
                {"identity": "a", "name": "A", "version": "1", "license": "MIT\\n", "notice": "Uses B\\n"},
                {"identity": "c", "name": "C", "version": "2", "license": "BSD\\n"}
              ],
              "notShipped": [{"identity": "d", "version": "3"}]
            }
            """
        let packages = try Acknowledgement.decode(Data(json.utf8))
        #expect(packages.map(\.name) == ["A", "C"])
        #expect(packages.map(\.licenseParagraphs) == [["MIT", "Uses B"], ["BSD"]])
    }

    private static let licenses: [(String, [String])] = [
        ("MIT License\n\n\nCopyright (c) 2026 A\n", ["MIT License", "Copyright (c) 2026 A"]),
        ("One\r\n\r\nTwo\r\n", ["One", "Two"]),
        (
            """
            Permission is hereby granted, free of charge, to any person obtaining a copy
            of this software and associated documentation files (the "Software"), to deal
            in the Software.
            """,
            [
                "Permission is hereby granted, free of charge, to any person obtaining a copy of this software "
                    + "and associated documentation files (the \"Software\"), to deal in the Software."
            ]
        ),
        (
            """
                                             Apache License
                                       Version 2.0, January 2004
                                    http://www.apache.org/licenses/
            """,
            ["Apache License\nVersion 2.0, January 2004\nhttp://www.apache.org/licenses/"]
        ),
        (
            """
            Redistribution and use in source and binary forms are permitted provided that:
              * Redistributions of source code must retain the above copyright notice, this
                list of conditions.
              * Neither the name nor the marks may be used to endorse products derived from
                this software.
            """,
            [
                "Redistribution and use in source and binary forms are permitted provided that:\n"
                    + "* Redistributions of source code must retain the above copyright notice, this list of conditions.\n"
                    + "* Neither the name nor the marks may be used to endorse products derived from this software."
            ]
        ),
        (
            """
               3. Grant of Patent License. Subject to the terms and conditions of
                  Contributor that are necessarily infringed by their Contribution(s) alone
                  or a Contribution incorporated within the Work constitutes direct
                  or contributory patent infringement, then any patent licenses
                  granted to You under this License for that Work shall terminate
                  as of the date such litigation is filed.
            """,
            [
                "3. Grant of Patent License. Subject to the terms and conditions of Contributor that are necessarily "
                    + "infringed by their Contribution(s) alone or a Contribution incorporated within the Work "
                    + "constitutes direct or contributory patent infringement, then any patent licenses granted to You "
                    + "under this License for that Work shall terminate as of the date such litigation is filed."
            ]
        ),
        (
            """
            The files below hold code from other projects, and each keeps the license it had:
            =====================================================================
            houdini, by Vicent Marti
            """,
            [
                "The files below hold code from other projects, and each keeps the license it had:\n"
                    + "=====================================================================\n"
                    + "houdini, by Vicent Marti"
            ]
        ),
        (
            """
            Copyright (c) 2014 - 2020 Apple Inc. and the Swift project authors
            Licensed under Apache License v2.0 with Runtime Library Exception
            See https://swift.org/LICENSE.txt for license information
            SPDX-License-Identifier: Apache-2.0
            """,
            [
                "Copyright (c) 2014 - 2020 Apple Inc. and the Swift project authors\n"
                    + "Licensed under Apache License v2.0 with Runtime Library Exception\n"
                    + "See https://swift.org/LICENSE.txt for license information\n"
                    + "SPDX-License-Identifier: Apache-2.0"
            ]
        ),
    ]

    /// Lines an author broke to fit a fixed width become one paragraph, and every other line
    /// break stays.
    @Test(arguments: licenses)
    func joinsOnlyLinesBrokenToFitAWidth(text: String, paragraphs: [String]) {
        #expect(Acknowledgement.paragraphs(of: text) == paragraphs)
    }
}

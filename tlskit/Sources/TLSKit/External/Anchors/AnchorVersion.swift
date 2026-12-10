// TLSKit
// Copyright (C) Ian Spence and other TLSKit Contributors
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Lesser General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Lesser General Public License for more details.
//
// You should have received a copy of the GNU Lesser General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Foundation

// This file is modified by the update-root-ca-bundles.sh script

#if DEBUG
nonisolated(unsafe) internal var EmbeddedAnchorBundleVersion = "bundle_2026120712"
#else
internal let EmbeddedAnchorBundleVersion = "bundle_2026120712"
#endif

internal let AnchorBundleSigningKey = """
-----BEGIN PUBLIC KEY-----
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
qnOUOBSI
-----END PUBLIC KEY-----
"""

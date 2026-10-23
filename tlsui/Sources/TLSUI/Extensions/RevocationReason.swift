// TLS Inspector
// Copyright (C) Ian Spence and other TLS Inspector Contributors
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Foundation
import TLSKit
import Localization

internal extension RevocationReason {
    @MainActor
    func Localized() -> String {
        switch self {
        case .keyCompromise:
            return Localize.revocationreasonkeycompromise()
        case .caCompromise:
            return Localize.revocationreasoncacompromise()
        case .affiliationChanged:
            return Localize.revocationreasonaffiliationchanged()
        case .superseded:
            return Localize.revocationreasonsuperseded()
        case .cessationOfOperation:
            return Localize.revocationreasoncessationofoperation()
        case .privilegeWithdrawn:
            return Localize.revocationreasonprivilegewithdrawn()
        case .aaCompromise:
            return Localize.revocationreasonaacompromise()
        case .unknown:
            return Localize.revocationreasonunknown()
        }
    }
}

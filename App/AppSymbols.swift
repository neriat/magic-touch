import SwiftUI

// The app draws every hand itself (docs/07 §0.1): the hands are custom symbols in
// Assets.xcassets named `mt.hand…`, built by brand/scripts/build_icons.py. Any other icon is an
// SF Symbol. These helpers take either kind of name, so a symbol table (RulePresentation) can mix them.

extension Image {
    /// An `mt.` custom symbol from the asset catalog, or else an SF Symbol.
    init(symbol name: String) {
        if name.hasPrefix("mt.") {
            self.init(name)
        } else {
            self.init(systemName: name)
        }
    }
}

extension Label where Title == Text, Icon == Image {
    /// `Label(_:systemImage:)` that also accepts the app's `mt.` custom symbols.
    init(_ title: some StringProtocol, symbol name: String) {
        self.init {
            Text(title)
        } icon: {
            Image(symbol: name)
        }
    }
}

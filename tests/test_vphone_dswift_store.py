"""Check apps that use the App Store, on Linux."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
with patch.object(sys, "path", [str(ROOT / "swift-host"), *sys.path]):
    from support import Support, rewrite


class Choice(unittest.TestCase):
    def test_only_apps_that_import_it_get_it(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "App.swift"
            for line, needed in (("// StoreKit", False), ("import StoreKit", True), ("@preconcurrency import StoreKit", True)):
                path.write_text(f"import SwiftUI\n{line}\n")
                self.assertEqual("StoreKit" in Support([path]).modules, needed, line)

    def test_a_transaction_is_the_stores_where_swiftui_is_not_imported(self):
        use = "\nlet all = Transaction.all\n"
        self.assertEqual(rewrite("import StoreKit" + use), "import StoreKit; import struct StoreKit.Transaction" + use)
        for text in ("import StoreKit\nimport SwiftUI" + use, "import StoreKit\n", "import SwiftUI" + use):
            self.assertEqual(rewrite(text), text)


@unittest.skipUnless(shutil.which("swiftc") and sys.platform == "linux", "Swift on Linux")
class Apps(unittest.TestCase):
    def test_a_store_that_sells_nothing(self):
        store = """import Foundation
import StoreKit
@MainActor final class Shop: ObservableObject {
    @Published var said = "closed"
    @Published var news = "no news"
    private var updates: Task<Void, Never>?
    init() {
        updates = Task {
            for await result in Transaction.updates { news = result.unsafePayloadValue.productID }
            news = "ended"
        }
    }
    func open() async {
        do {
            let products = try await Product.products(for: ["one", "two"])
            var owned = 0
            for await case .verified(let transaction) in Transaction.currentEntitlements where transaction.revocationDate == nil { owned += 1 }
            let lifetime = await Transaction.currentEntitlement(for: "one")
            try await AppStore.sync()
            said = "\\(products.count) products, \\(owned) owned, \\(lifetime == nil)"
        } catch { said = "failed" }
    }
}
"""
        root = """import StoreKit
import SwiftUI
struct Root: View {
    @StateObject private var shop = Shop()
    @State private var managing = false
    @State private var refunding = false
    @State private var refund = "no refund"
    var body: some View { VStack {
        Text(shop.said)
        Text(shop.news)
        Text(refund)
        Text(managing ? "managing" : "not managing")
        Button("Open") { Task { await shop.open() } }
        Button("Review") { SKStoreReviewController.requestReview() }
        Button("Manage") { managing = true }
        Button("Refund") { refunding = true }
        ProductView(id: "one") { Image(systemName: "star") }.productViewStyle(.compact)
        StoreView(ids: ["two"]).storeButton(.visible, for: .restorePurchases).onInAppPurchaseCompletion { _, result in
            if case .success(.success) = result { refund = "bought" }
        }
    }
    .manageSubscriptionsSheet(isPresented: $managing)
    .refundRequestSheet(for: 1, isPresented: $refunding) { result in
        if case .failure(.failed) = result { refund = "refused" }
    } }
}
"""
        # Uses SwiftUI's own Transaction beside the store.
        other = """import SwiftUI
func still(_ change: () -> Void) { withTransaction(Transaction(animation: nil), change) }
"""
        steps = [["expect", "closed"], ["expect", "Unavailable"], ["tap", "Open"], ["eventually", "0 products, 0 owned, true", "5000"], ["expect", "no news"],
                 ["tap", "Review"], ["did", "review", "request"], ["tap", "Manage"], ["expect", "not managing"], ["tap", "Refund"], ["expect", "refused"]]
        with tempfile.TemporaryDirectory() as temp:
            work = Path(temp)
            for name, text in (("Root", root), ("Shop", store), ("Other", other)):
                (work / f"{name}.swift").write_text(text)
            (work / "check.json").write_text(json.dumps({"check": steps}))
            result = subprocess.run(
                [ROOT / "vphone", "swift", "Root.swift", "Shop.swift", "Other.swift", "--view", "Root", "--checks", "check.json", "--output", "out"],
                cwd=work, env=dict(os.environ, XDG_CACHE_HOME=str(work / "cache")), capture_output=True, text=True, timeout=300)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
        for line in ("Product.products: the store has no products", "Transaction.currentEntitlements: there are no purchases",
                     "manageSubscriptionsSheet: no App Store sheet opens"):
            self.assertIn("Not real: " + line, output)


if __name__ == "__main__":
    unittest.main()

import SwiftUI
import UIKit

private struct LCAppListToolbar: View {
    let canEditLayout: Bool
    let canInstall: Bool
    let sideStoreAvailable: Bool
    let search: () -> Void
    let editLayout: () -> Void
    let openLink: () -> Void
    let showHelp: () -> Void
    let installIPA: () -> Void
    let installFromURL: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 14) {
            Button(action: search) {
                toolbarSymbol("magnifyingglass")
            }
            .accessibilityLabel("Search")
            .buttonStyle(LCGlassToolbarButtonStyle())
            .modifier(LCGlassToolbarButtonModifier())

            Menu {
                if canEditLayout {
                    Button(action: editLayout) {
                        Label("lc.appList.editLayout".loc, systemImage: "square.grid.2x2")
                    }
                }
                Button(action: openLink) {
                    Label("lc.appList.openLink".loc, systemImage: "link")
                }
                Button(action: showHelp) {
                    Label(sideStoreAvailable ? "SideStore" : "lc.helpView.title".loc,
                          systemImage: sideStoreAvailable ? "app" : "questionmark")
                }
            } label: {
                toolbarSymbol("ellipsis")
            }
            .accessibilityLabel("More")
            .buttonStyle(LCGlassToolbarButtonStyle())
            .modifier(LCGlassToolbarButtonModifier())

            Menu {
                Button(action: installIPA) {
                    Label("lc.appList.installFromIpa".loc, systemImage: "doc.badge.plus")
                }
                Button(action: installFromURL) {
                    Label("lc.appList.installFromUrl".loc, systemImage: "link.badge.plus")
                }
            } label: {
                toolbarSymbol("plus")
            }
            .accessibilityLabel("Add")
            .buttonStyle(LCGlassToolbarButtonStyle())
            .disabled(!canInstall)
            .modifier(LCGlassToolbarButtonModifier())
        }
        .fixedSize()
        .environment(\.layoutDirection, .leftToRight)
    }

    private func toolbarSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 22, weight: .regular))
            .foregroundStyle(colorScheme == .dark ? Color.white : Color.primary)
            .frame(width: 48, height: 40)
            .contentShape(Capsule())
    }

}

private struct LCGlassToolbarButtonModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content
                .glassEffect(.clear.interactive(), in: Capsule())
        } else if reduceTransparency {
            content
                .background(colorScheme == .dark ? LCVisualTheme.charcoalEnd : Color(uiColor: .secondarySystemBackground), in: Capsule())
        } else {
            content
                .background(.thinMaterial, in: Capsule())
        }
    }
}

private struct LCGlassToolbarButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

// The tab bar and the optional Apps sheet both host the same UIKit navigation stack.
struct LCAppListView: UIViewControllerRepresentable {
    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var sceneDelegate: SceneDelegate
    @EnvironmentObject private var downloadHelper: DownloadHelper
    @AppStorage("LCIconColumns", store: LCUtils.appGroupUserDefault) private var columns = LCAppGridLayout.defaultColumns
    @AppStorage("darkModeIcon", store: LCUtils.appGroupUserDefault) private var darkIcon = false
    @AppStorage("LCStrictHiding", store: LCUtils.appGroupUserDefault) private var strictHiding = false

    func makeUIViewController(context: Context) -> UINavigationController {
        let home = LCAppListViewController(sharedModel: sharedModel, sceneDelegate: sceneDelegate, downloadHelper: downloadHelper)
        let navigation = UINavigationController(rootViewController: home)
        let background = LCUIKitGlobalBackgroundView(frame: navigation.view.bounds)
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        navigation.view.insertSubview(background, at: 0)
        navigation.view.backgroundColor = .clear
        navigation.view.isOpaque = false
        navigation.navigationBar.isTranslucent = true


let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundColor = .clear
        appearance.shadowColor = .clear
        appearance.shadowImage = nil

        let titleColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .white : .label
        }
        appearance.titleTextAttributes = [.foregroundColor: titleColor]
        appearance.largeTitleTextAttributes = [.foregroundColor: titleColor]
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.compactAppearance = appearance
        navigation.navigationBar.tintColor = titleColor
        home.view.backgroundColor = .clear
        home.view.isOpaque = false
        return navigation
    }

    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        guard let home = navigation.viewControllers.first as? LCAppListViewController else { return }
        home.update(columns: columns, darkIcon: darkIcon, strictHiding: strictHiding)
    }
}

extension LCAppGridLayout {
    static let defaultColumns = SharedModel.isPhone ? 4 : 6
}

final class LCAppListViewController: UIViewController, LCAppModelDelegate, UISearchResultsUpdating,
                                    UISearchControllerDelegate, UISearchBarDelegate {
    let sharedModel: SharedModel
    let sceneDelegate: SceneDelegate
    let downloadHelper: DownloadHelper
    private let grid = LCAppGrid()
    private let search = UISearchController(searchResultsController: nil)
    let installProgress = UIProgressView(progressViewStyle: .bar)
    var installObserver: NSKeyValueObservation?
    var installing = false {
        didSet {
            installProgress.isHidden = !installing
            if !installing {
                installObserver = nil
                installProgress.progress = 0
            }
            updateToolbar()
        }
    }
    var exportTemporaryDirectory: URL?
    weak var webController: UIViewController?

    private var columns = LCAppGridLayout.defaultColumns
    private var darkIcon = false
    private var strictHiding = false
    private var lastApps: [LCAppModel] = []
    private var lastHiddenApps: [LCAppModel] = []
    private var unlocked = false
    private var displayedAppCount = 0
    private var query = ""
    private var isDismissingSearch = false
    private var toolbarHostingController: UIHostingController<LCAppListToolbar>?
    private let appTitleLabel = UILabel()
    private let appCountLabel = UILabel()
    var canEditLayout: Bool { sharedModel.canEditAppGrid && query.isEmpty }

    init(sharedModel: SharedModel, sceneDelegate: SceneDelegate, downloadHelper: DownloadHelper) {
        self.sharedModel = sharedModel
        self.sceneDelegate = sceneDelegate
        self.downloadHelper = downloadHelper
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let exportTemporaryDirectory {
            try? FileManager.default.removeItem(at: exportTemporaryDirectory)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "lc.appList.myApps".loc
        navigationController?.navigationBar.prefersLargeTitles = false
        navigationItem.largeTitleDisplayMode = .never
        configureTitleView()
        search.searchResultsUpdater = self
        search.delegate = self
        search.searchBar.delegate = self
        search.obscuresBackgroundDuringPresentation = false
        definesPresentationContext = true

        if !sharedModel.canEditAppGrid {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshSharedLayout),
                                                   name: UIScene.didActivateNotification, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(refreshOnForeground),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        grid.controller = self
        let collection = grid.collection
        // Search animates the top inset while the keyboard resizes the host.
        // Keep the grid's top edge fixed even if its height and position animate out of sync.
        collection.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        collection.frame = view.bounds
        collection.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = .clear
        view.addSubview(collection)
        setContentScrollView(collection, for: .top)
        installProgress.isHidden = !installing
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Settings may have changed an icon, lock state or the selected container.
        refresh()
    }

    @objc private func refreshSharedLayout(_ notification: Notification) {
        guard let scene = view.window?.windowScene, notification.object as? UIScene === scene else { return }
        refresh()
    }

    @objc private func refreshOnForeground() {
        refresh()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.navigationBar.attachProgressView(installProgress)
        handleAppRequest()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        installProgress.removeFromSuperview()
        if isEditing { setEditing(false, animated: false) }
        if navigationController?.topViewController === self {
            dismissSearch(clearQuery: true)
        }
    }

    func update(columns: Int, darkIcon: Bool, strictHiding: Bool) {
        let changed = self.columns != columns || self.darkIcon != darkIcon
            || self.strictHiding != strictHiding || sharedModel.apps != lastApps
            || sharedModel.hiddenApps != lastHiddenApps || sharedModel.isHiddenAppUnlocked != unlocked
        self.columns = columns
        self.darkIcon = darkIcon
        self.strictHiding = strictHiding
        guard isViewLoaded else { return }
        if changed {
            let countChanged = sharedModel.apps.count != lastApps.count || sharedModel.hiddenApps.count != lastHiddenApps.count
            refresh(animateChanges: countChanged && unlocked == sharedModel.isHiddenAppUnlocked)
        }
        if sharedModel.appRequest != nil {
            DispatchQueue.main.async { [weak self] in self?.handleAppRequest() }
        }
    }

    private func refresh(animateChanges: Bool = false) {
        lastApps = sharedModel.apps
        lastHiddenApps = sharedModel.hiddenApps
        unlocked = sharedModel.isHiddenAppUnlocked
        for model in lastApps + lastHiddenApps {
            model.delegate = self
        }

        func results(_ apps: [LCAppModel], hidden: Bool) -> [LCAppModel] {
            let order = sharedModel.gridOrder(hidden: hidden)
            let ordered = order.restore(apps, id: \.gridIdentifier)
            guard !query.isEmpty else { return ordered }
            return ordered.filter {
                $0.displayName.localizedCaseInsensitiveContains(query) || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
            }
        }

        let visible = results(lastApps, hidden: false)
        // Never let a search or the total count reveal a locked app.
        let showHidden = strictHiding ? unlocked : !lastHiddenApps.isEmpty
        let hidden = unlocked ? results(lastHiddenApps, hidden: true) : []
        let count = visible.count + hidden.count
        displayedAppCount = count
        var footer: [String] = []
        if showHidden && lastHiddenApps.isEmpty {
            footer.append("lc.appList.hideAppTip".loc)
        }
        if count == 0 && query.isEmpty {
            footer.append((sharedModel.multiLCStatus == 2 ? "lc.appList.convertToSharedToShowInLC2" : "lc.appList.installTip").loc)
        }
        if sharedModel.multiLCStatus == 2 {
            footer.append("lc.appList.manageInPrimaryTip".loc)
        }
        grid.display(visible, hidden: showHidden ? hidden : nil,
                     skeletonCount: showHidden && !unlocked ? lastHiddenApps.count : 0,
                     footer: footer.joined(separator: "\n\n"),
                     darkIcon: darkIcon, columns: columns, animateChanges: animateChanges)
        updateToolbar()
    }

    private func updateToolbar() {
        updateAppCountLabel()
        if isEditing {
            navigationItem.leftBarButtonItems = nil
            navigationItem.rightBarButtonItems = [UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                self?.setEditing(false, animated: true)
            })]
            return
        }
        if installing {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            navigationItem.leftBarButtonItem = UIBarButtonItem(customView: spinner)
        } else {
            navigationItem.leftBarButtonItem = nil
        }

        let toolbar = LCAppListToolbar(
            canEditLayout: sharedModel.canEditAppGrid && canEditLayout && (!lastApps.isEmpty || (unlocked && !lastHiddenApps.isEmpty)),
            canInstall: sharedModel.multiLCStatus != 2 && !installing,
            sideStoreAvailable: UserDefaults.sideStoreExist(),
            search: { [weak self] in
                self?.toggleSearch()
            },
            editLayout: { [weak self] in self?.setEditing(true, animated: true) },
            openLink: { [weak self] in Task { await self?.promptForLink() } },
            showHelp: { [weak self] in
                guard let self else { return }
                if UserDefaults.sideStoreExist() {
                    LCUtils.openSideStore(delegate: self)
                } else {
                    self.showHelp()
                }
            },
            installIPA: { [weak self] in self?.chooseIPA() },
            installFromURL: { [weak self] in Task { await self?.startInstallFromUrl() } }
        )
        if let toolbarHostingController {
            toolbarHostingController.rootView = toolbar
        } else {
            let hostingController = UIHostingController(rootView: toolbar)
            hostingController.view.backgroundColor = .clear
            hostingController.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                hostingController.view.widthAnchor.constraint(equalToConstant: 172),
                hostingController.view.heightAnchor.constraint(equalToConstant: 40)
            ])
            toolbarHostingController = hostingController
            let item = UIBarButtonItem(customView: hostingController.view)
if #available(iOS 26.0, *) {
    item.hidesSharedBackground = true
}
navigationItem.rightBarButtonItem = item

        }
        if let toolbarHostingController {
            let item = UIBarButtonItem(customView: toolbarHostingController.view)
if #available(iOS 26.0, *) {
    item.hidesSharedBackground = true
}
navigationItem.rightBarButtonItem = item

        }
    }

    private func configureTitleView() {
        appTitleLabel.text = title
        appTitleLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(
            for: .systemFont(ofSize: 26, weight: .semibold)
        )
        appTitleLabel.adjustsFontForContentSizeCategory = true
        appTitleLabel.textColor = .label
        appTitleLabel.textAlignment = .natural
        appCountLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 14, weight: .regular)
        )
        appCountLabel.adjustsFontForContentSizeCategory = true
        appCountLabel.textColor = .secondaryLabel
        appCountLabel.textAlignment = .natural
        let titleStack = UIStackView(arrangedSubviews: [appTitleLabel, appCountLabel])
        titleStack.axis = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 1
        navigationItem.titleView = titleStack
        updateAppCountLabel()
    }

    private func updateAppCountLabel() {
        appCountLabel.text = "lc.appList.appCounter %lld".localizeWithFormat(displayedAppCount)
    }

    private func toggleSearch() {
        guard !isDismissingSearch else { return }
        if search.isActive {
            dismissSearch(clearQuery: true)
            return
        }

        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = true
        search.isActive = true
        DispatchQueue.main.async { [weak self] in
            self?.search.searchBar.becomeFirstResponder()
        }
    }

    func dismissSearch(clearQuery: Bool) {
        guard !isDismissingSearch else { return }
        isDismissingSearch = true
        defer { isDismissingSearch = false }

        search.searchBar.resignFirstResponder()
        search.isActive = false
        if clearQuery {
            search.searchBar.text = nil
            if !query.isEmpty {
                query = ""
                refresh()
            }
        }
        navigationItem.searchController = nil
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        dismissSearch(clearQuery: true)
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        dismissSearch(clearQuery: true)
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        guard editing != isEditing, !editing || canEditLayout else { return }
        super.setEditing(editing, animated: animated)
        if editing {
            view.endEditing(true)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        search.searchBar.isUserInteractionEnabled = !editing
        grid.setEditingLayout(editing)
        updateToolbar()
    }

    func unlockHiddenApps() {
        guard !isEditing, !sharedModel.isHiddenAppUnlocked else { return }
        Task {
            do {
                // The shared model publishes a successful unlock to the grid.
                _ = try await LCUtils.authenticateUser()
            } catch {
                showError(error.localizedDescription)
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != text else { return }
        query = text
        refresh()
    }

    func closeNavigationView() {
        navigationController?.popToRootViewController(animated: true)
    }
}

import UIKit
import GoogleMobileAds
import UserMessagingPlatform
import AppTrackingTransparency

/// AdMob for the page (window.ZXAds). Nothing starts until the page calls ZXAds.start(), which it only
/// does when the server config turns ads on, and an ad appears only where the page asks for one.
/// The ad units for iOS come from Info.plist (ZXAdUnits); test mode always uses Google's test units.
final class Ads: NSObject, FullScreenContentDelegate, BannerViewDelegate, NativeAdLoaderDelegate {
    private weak var host: WebViewController?
    private(set) var ready = false
    private var starting = false
    private var banner: BannerView?
    private var bannerSlot = ""
    private var showing: [ObjectIdentifier: (slot: String, rewarded: Bool)] = [:]
    private var earned = Set<ObjectIdentifier>()
    private var live: [AnyObject] = []          // keeps full-screen ads alive while on screen

    private static let testBanner = "ca-app-pub-3940256099942544/2435281174"
    private static let testInter = "ca-app-pub-3940256099942544/4411468910"
    private static let testReward = "ca-app-pub-3940256099942544/1712485313"
    private static let testNative = "ca-app-pub-3940256099942544/3986624511"
    private static let fresh: TimeInterval = 50 * 60

    // 1.0.120: the same ads as on Android. Full-screen and rewarded ads are loaded ahead of time
    private var readyInter: (ad: InterstitialAd, unit: String, at: Date)?
    private var interLoading = false
    private var readyReward: (ad: RewardedAd, unit: String, at: Date)?
    private var rewardLoading = false, rewardTest = false
    // image ad over a box of the page
    private var nativeLoader: AdLoader?
    private var nativeCard: NativeAdView?
    private var spareNative: (ad: NativeAd, unit: String, at: Date)?
    private var nativeSlot = "", nativeUnit = "", nativeWanted = false
    private var nativeFrame = CGRect.zero

    init(host: WebViewController) { self.host = host }

    private func unit(_ slot: String, test: Bool, testUnit: String) -> String? {
        if test { return testUnit }
        let units = Bundle.main.object(forInfoDictionaryKey: "ZXAdUnits") as? [String: String] ?? [:]
        if let u = units[slot], u.range(of: #"^ca-app-pub-\d{16}/\d{10}$"#, options: .regularExpression) != nil { return u }
        return nil
    }

    private func event(_ ev: String, _ slot: String = "", _ extra: [String: Any] = [:]) {
        var o: [String: Any] = ["ev": ev, "slot": slot]
        extra.forEach { o[$0.key] = $0.value }
        host?.sendToPage("zxAdEvent", o)
    }

    private func setStatus(_ s: String) { host?.setNativeValue("ads", s) }

    private func errorExtra(_ e: Error) -> [String: Any] {
        let n = e as NSError
        return ["code": n.code, "msg": String(n.localizedDescription.prefix(200))]
    }

    // MARK: start: consent (UMP) → App Tracking Transparency → SDK

    func start() {
        if ready { event("ready"); return }
        if starting { return }
        starting = true; setStatus("starting")
        ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters()) { [weak self] _ in
            guard let self = self, let vc = self.host else { return }
            ConsentForm.loadAndPresentIfRequired(from: vc) { [weak self] _ in self?.afterConsent() }
        }
    }

    private func afterConsent() {
        host?.setNativeValue("privacy", ConsentInformation.shared.privacyOptionsRequirementStatus == .required)
        guard ConsentInformation.shared.canRequestAds else {
            starting = false; setStatus("off"); event("noconsent"); return
        }
        let go = { [weak self] in
            MobileAds.shared.start { _ in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.ready = true; self.starting = false; self.setStatus("ready"); self.event("ready")
                }
            }
        }
        if #available(iOS 14.5, *), ATTrackingManager.trackingAuthorizationStatus == .notDetermined {
            // the system asks only while the app is active
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                ATTrackingManager.requestTrackingAuthorization { _ in DispatchQueue.main.async { go() } }
            }
        } else { go() }
    }

    func privacyOptions() {
        guard let vc = host else { return }
        ConsentForm.presentPrivacyOptionsForm(from: vc) { [weak self] _ in
            self?.host?.setNativeValue("privacy", ConsentInformation.shared.privacyOptionsRequirementStatus == .required)
        }
    }

    // MARK: banner (under the page)

    func showBanner(slot: String, test: Bool) {
        guard ready, let vc = host else { event("failed", slot, ["why": "notready"]); return }
        guard let u = unit(slot, test: test, testUnit: Self.testBanner) else { event("failed", slot, ["why": "nounit"]); return }
        hideBanner()
        let width = vc.view.bounds.width
        let b = BannerView(adSize: currentOrientationAnchoredAdaptiveBanner(width: width))
        b.adUnitID = u
        b.rootViewController = vc
        b.delegate = self
        banner = b; bannerSlot = slot
        vc.setBanner(b)
        b.load(Request())
    }

    func hideBanner() {
        banner?.removeFromSuperview(); banner = nil
        host?.setBanner(nil)
    }

    func bannerViewDidReceiveAd(_ bannerView: BannerView) { event("shown", bannerSlot) }

    func bannerView(_ bannerView: BannerView, didFailToReceiveAdWithError error: Error) {
        let s = bannerSlot
        hideBanner()
        event("failed", s, errorExtra(error))
    }

    // MARK: full-screen ads

    /// shown only when it is loaded already: nothing pops up late
    func preloadInterstitial(slot: String, test: Bool) {
        guard ready, !interLoading, let u = unit(slot, test: test, testUnit: Self.testInter) else { return }
        if let r = readyInter, r.unit == u, Date().timeIntervalSince(r.at) < Self.fresh { return }
        interLoading = true
        InterstitialAd.load(with: u, request: Request()) { [weak self] ad, _ in
            guard let self = self else { return }
            self.interLoading = false
            guard let ad = ad else { return }
            self.readyInter = (ad, u, Date())
            self.host?.setNativeValue("inter", true)
        }
    }

    func showInterstitial(slot: String, test: Bool) {
        guard ready else { event("failed", slot, ["why": "notready"]); return }
        guard let u = unit(slot, test: test, testUnit: Self.testInter) else { event("failed", slot, ["why": "nounit"]); return }
        if let r = readyInter, r.unit == u, Date().timeIntervalSince(r.at) < Self.fresh {
            readyInter = nil; host?.setNativeValue("inter", false)
            play(r.ad, slot); return
        }
        readyInter = nil; host?.setNativeValue("inter", false)
        guard test else { event("failed", slot, ["why": "notloaded"]); preloadInterstitial(slot: slot, test: false); return }
        InterstitialAd.load(with: u, request: Request()) { [weak self] ad, err in
            guard let self = self else { return }
            guard let ad = ad else { self.event("failed", slot, err.map(self.errorExtra) ?? [:]); return }
            self.play(ad, slot)
        }
    }

    private func play(_ ad: InterstitialAd, _ slot: String) {
        guard let vc = host else { event("failed", slot); return }
        ad.fullScreenContentDelegate = self
        showing[ObjectIdentifier(ad)] = (slot, false)
        live.append(ad)
        ad.present(from: vc)
        event("shown", slot)
    }

    func preloadRewarded(slot: String, test: Bool) {
        guard ready, !rewardLoading, let u = unit(slot, test: test, testUnit: Self.testReward) else { return }
        if let r = readyReward, r.unit == u, Date().timeIntervalSince(r.at) < Self.fresh { return }
        rewardLoading = true
        RewardedAd.load(with: u, request: Request()) { [weak self] ad, _ in
            guard let self = self else { return }
            self.rewardLoading = false
            if let ad = ad { self.readyReward = (ad, u, Date()) }
        }
    }

    func showRewarded(slot: String, test: Bool) {
        rewardTest = test
        guard ready else { event("failed", slot, ["why": "notready"]); return }
        guard let u = unit(slot, test: test, testUnit: Self.testReward) else { event("failed", slot, ["why": "nounit"]); return }
        if let r = readyReward, r.unit == u, Date().timeIntervalSince(r.at) < Self.fresh { readyReward = nil; play(r.ad, slot); return }
        RewardedAd.load(with: u, request: Request()) { [weak self] ad, err in
            guard let self = self else { return }
            guard let ad = ad else { self.event("failed", slot, err.map(self.errorExtra) ?? [:]); return }
            self.play(ad, slot)
        }
    }

    private func play(_ ad: RewardedAd, _ slot: String) {
        guard let vc = host else { event("failed", slot); return }
        let id = ObjectIdentifier(ad)
        ad.fullScreenContentDelegate = self
        showing[id] = (slot, true)
        live.append(ad)
        ad.present(from: vc) { [weak self] in self?.earned.insert(id) }
    }

    // MARK: image ad (native) over a box the page keeps free; the page sends the box's place in points

    func showNative(slot: String, test: Bool, frame: CGRect) {
        guard ready, let vc = host else { event("failed", slot, ["why": "notready"]); return }
        guard let u = unit(slot, test: test, testUnit: Self.testNative) else { event("failed", slot, ["why": "nounit"]); return }
        hideNative()
        nativeSlot = slot; nativeUnit = u; nativeFrame = frame; nativeWanted = true
        if let s = spareNative {
            spareNative = nil
            if s.unit == u, Date().timeIntervalSince(s.at) < Self.fresh { place(s.ad); return }
        }
        let l = AdLoader(adUnitID: u, rootViewController: vc, adTypes: [.native], options: nil)
        l.delegate = self
        nativeLoader = l
        l.load(Request())
    }

    func hideNative() {
        nativeWanted = false
        nativeCard?.removeFromSuperview(); nativeCard = nil
    }

    func setNativeVisible(_ on: Bool) { nativeCard?.isHidden = !on }

    func moveNative(_ f: CGRect) {
        nativeFrame = f
        guard let v = nativeCard else { return }
        if f.width < 50 || f.height < 50 { v.isHidden = true; return }
        v.frame = host?.adFrame(f) ?? f
    }

    func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
        if nativeAd.mediaContent.hasVideoContent {   // pictures only, like on Android
            if adLoader === nativeLoader, nativeWanted { let s = nativeSlot; hideNative(); event("failed", s, ["why": "video"]) }
            return
        }
        // the box was closed meanwhile: keep the ad for the next time the same place opens
        if adLoader === nativeLoader, nativeWanted { place(nativeAd) } else { spareNative = (nativeAd, adLoader.adUnitID, Date()) }
    }

    func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: Error) {
        guard adLoader === nativeLoader, nativeWanted else { return }
        let s = nativeSlot
        hideNative()
        event("failed", s, errorExtra(error))
    }

    private func place(_ ad: NativeAd) {
        guard let vc = host else { return }
        ad.rootViewController = vc
        let gold = UIColor(red: 0.95, green: 0.77, blue: 0.43, alpha: 1), dark = UIColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1)
        let v = NativeAdView(frame: vc.adFrame(nativeFrame))
        v.backgroundColor = UIColor(red: 0.106, green: 0.118, blue: 0.153, alpha: 1)
        v.layer.cornerRadius = 12; v.layer.borderWidth = 1; v.clipsToBounds = true
        v.layer.borderColor = UIColor(red: 0.17, green: 0.19, blue: 0.26, alpha: 1).cgColor

        let tag = UILabel()
        tag.text = " Ad · إعلان "; tag.font = .systemFont(ofSize: 10); tag.textColor = dark; tag.backgroundColor = gold
        tag.layer.cornerRadius = 4; tag.clipsToBounds = true
        tag.setContentCompressionResistancePriority(.required, for: .horizontal); tag.setContentHuggingPriority(.required, for: .horizontal)
        let head = UILabel()
        head.text = ad.headline; head.font = .boldSystemFont(ofSize: 13); head.textColor = .white; head.lineBreakMode = .byTruncatingTail
        let cta = UIButton(type: .custom)
        cta.setTitle(ad.callToAction, for: .normal); cta.setTitleColor(dark, for: .normal); cta.backgroundColor = gold
        cta.titleLabel?.font = .boldSystemFont(ofSize: 13); cta.layer.cornerRadius = 9
        cta.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        cta.isUserInteractionEnabled = false   // Google's view takes the tap
        cta.isHidden = ad.callToAction == nil
        cta.setContentCompressionResistancePriority(.required, for: .horizontal); cta.setContentHuggingPriority(.required, for: .horizontal)

        let top = UIStackView(arrangedSubviews: [tag, head])
        top.spacing = 8; top.alignment = .center
        let box: UIStackView
        if nativeFrame.height < 130 {   // a row in a list
            let sub = UILabel()
            sub.text = ad.body ?? ad.advertiser; sub.font = .systemFont(ofSize: 11); sub.textColor = .lightGray; sub.lineBreakMode = .byTruncatingTail
            let mid = UIStackView(arrangedSubviews: [top, sub])
            mid.axis = .vertical; mid.spacing = 3
            box = UIStackView(arrangedSubviews: [mid, cta])
            box.alignment = .center
            cta.heightAnchor.constraint(equalToConstant: 32).isActive = true
        } else {
            let media = MediaView()
            media.mediaContent = ad.mediaContent; media.contentMode = .scaleAspectFill; media.clipsToBounds = true
            media.setContentHuggingPriority(.defaultLow, for: .vertical); media.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            box = UIStackView(arrangedSubviews: [top, media, cta])
            box.axis = .vertical
            cta.heightAnchor.constraint(equalToConstant: 38).isActive = true
            v.mediaView = media
        }
        box.spacing = 8
        box.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(box)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10), box.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
            box.topAnchor.constraint(equalTo: v.topAnchor, constant: 8), box.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -9)
        ])
        // only the button and the picture open the ad: a tap on the title or the text does nothing
        v.callToActionView = cta
        v.nativeAd = ad
        nativeCard = v
        vc.addAdView(v)
        event("shown", nativeSlot)
    }

    private func finish(_ ad: FullScreenPresentingAd) -> (slot: String, rewarded: Bool, earned: Bool)? {
        let id = ObjectIdentifier(ad)
        guard let s = showing.removeValue(forKey: id) else { return nil }
        let got = earned.remove(id) != nil
        live.removeAll { ObjectIdentifier($0) == id }
        return (s.slot, s.rewarded, got)
    }

    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) {
        guard let s = finish(ad) else { return }
        event("closed", s.slot, s.rewarded ? ["earned": s.earned] : [:])
        if s.rewarded { preloadRewarded(slot: s.slot, test: rewardTest) }   // the next one is ready at once
    }

    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        guard let s = finish(ad) else { return }
        event("failed", s.slot, errorExtra(error))
    }
}

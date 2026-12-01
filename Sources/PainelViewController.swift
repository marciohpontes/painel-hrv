import UIKit
import WebKit

/// Tela única do app: o painel (Web/index.html, versão 21 do painel_carro.py)
/// aberto em tela cheia a partir do servidor interno http://localhost:8080.
class PainelViewController: UIViewController, WKNavigationDelegate {

    private var web: WKWebView!
    private let obd = OBDLeitor()
    private lazy var servidor = ServidorLocal(obd: obd)

    override func loadView() {
        let conf = WKWebViewConfiguration()
        conf.allowsInlineMediaPlayback = true
        conf.mediaTypesRequiringUserActionForPlayback = []

        web = WKWebView(frame: .zero, configuration: conf)
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        if #available(iOS 11.0, *) {
            web.scrollView.contentInsetAdjustmentBehavior = .never
        }
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        servidor.iniciar()
        obd.iniciar()
        // pequena espera para o servidor interno começar a escutar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.abrirPainel() }
    }

    private func abrirPainel() {
        let url = URL(string: "http://localhost:\(ServidorLocal.porta)/")!
        web.load(URLRequest(url: url))
    }

    // se o painel não abrir (servidor ainda subindo), tenta de novo
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.abrirPainel() }
    }

    // links "Abrir no app" (YouTube/Spotify/Google Maps) saem do painel e abrem o app certo
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url, url.host != "localhost" {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }
}

import UIKit
import WebKit

/// Agente de usuário do Safari do iPad: o Google aceita login e o YouTube abre a versão certa.
let agenteSafari = "Mozilla/5.0 (iPad; CPU OS 16_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

/// Tela única do app: o painel (Web/index.html) aberto em tela cheia a partir do
/// servidor interno http://localhost:8080.
/// O YouTube toca numa segunda janela (por cima do card do vídeo) aberta direto no
/// youtube.com. Assim ela usa a sua conta Google, que fica salva dentro do app.
class PainelViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler, WKUIDelegate {

    private var web: WKWebView!
    private var yt: WKWebView!
    private let obd = OBDLeitor()
    private let gps = Localizacao()
    private lazy var servidor = ServidorLocal(obd: obd, gps: gps)
    private let pool = WKProcessPool()
    private var videoAtual: String?
    private var usandoPaginaMovel = false

    /// Todas as janelas usam o mesmo "cofre" de cookies: o login vale para todas.
    private func configuracao() -> WKWebViewConfiguration {
        let conf = WKWebViewConfiguration()
        conf.processPool = pool
        conf.websiteDataStore = .default()
        conf.allowsInlineMediaPlayback = true
        conf.mediaTypesRequiringUserActionForPlayback = []
        conf.applicationNameForUserAgent = "Version/16.6 Safari/605.1.15"
        return conf
    }

    override func loadView() {
        let conf = configuracao()
        conf.userContentController.add(self, name: "painel")

        web = WKWebView(frame: .zero, configuration: conf)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.bounces = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        view = web
        criarJanelaYouTube()
    }

    private func criarJanelaYouTube() {
        let conf = configuracao()
        // 1) se o player embutido der erro (vídeo que não deixa embutir), avisa o app
        // 2) na página do m.youtube.com (plano B), mostra só o vídeo
        let js = """
        (function () {
          setInterval(function () {
            if (document.querySelector('.ytp-error')) { try { window.webkit.messageHandlers.yt.postMessage('erro'); } catch (e) {} }
          }, 1500);
          if (location.hostname.indexOf('m.youtube.com') >= 0) {
            var s = document.createElement('style');
            s.textContent = 'ytm-mobile-topbar-renderer,header,ytm-pivot-bar-renderer,.watch-below-the-player,ytm-item-section-renderer{display:none!important}' +
              '#player-container-id,.player-container{position:fixed!important;left:0!important;top:0!important;width:100vw!important;height:100vh!important;z-index:99999!important;margin:0!important;padding:0!important}' +
              'body{background:#000!important}video{object-fit:contain!important}';
            (document.head || document.documentElement).appendChild(s);
          }
        })();
        """
        conf.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        conf.userContentController.add(self, name: "yt")

        yt = WKWebView(frame: .zero, configuration: conf)
        yt.customUserAgent = agenteSafari
        yt.isOpaque = false
        yt.backgroundColor = .black
        yt.scrollView.isScrollEnabled = false
        yt.scrollView.contentInsetAdjustmentBehavior = .never
        yt.navigationDelegate = self
        yt.uiDelegate = self
        yt.clipsToBounds = true
        yt.isHidden = true
        web.addSubview(yt)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        servidor.iniciar()
        obd.iniciar()
        gps.iniciar()
        // pequena espera para o servidor interno começar a escutar
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.abrirPainel() }
    }

    private func abrirPainel() {
        let url = URL(string: "http://localhost:\(ServidorLocal.porta)/")!
        web.load(URLRequest(url: url))
    }

    // MARK: mensagens do painel (index.html)
    func userContentController(_ uc: WKUserContentController, didReceive msg: WKScriptMessage) {
        if msg.name == "yt" {
            // o player embutido falhou: abre o mesmo vídeo na página do YouTube para celular
            if !usandoPaginaMovel, let id = videoAtual { abrirPaginaMovel(id) }
            return
        }
        guard let d = msg.body as? [String: Any], let acao = d["acao"] as? String else { return }
        switch acao {
        case "video":
            if let id = d["id"] as? String { tocar(id, auto: (d["auto"] as? Bool) ?? true) }
        case "quadro":
            let visivel = (d["visivel"] as? Bool) ?? false
            if visivel, let x = d["x"] as? Double, let y = d["y"] as? Double,
               let w = d["w"] as? Double, let h = d["h"] as? Double {
                yt.frame = CGRect(x: x, y: y, width: w, height: h)
                yt.layer.cornerRadius = CGFloat((d["raio"] as? Double) ?? 0)
            }
            yt.isHidden = !visivel
        case "login":
            abrirLogin()
        case "sair":
            sairDaConta()
        default:
            break
        }
    }

    private func idValido(_ id: String) -> Bool {
        return id.count >= 6 && id.count <= 20 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private func tocar(_ id: String, auto: Bool = false) {
        guard idValido(id), let url = URL(string: "https://www.youtube.com/embed/\(id)?playsinline=1&rel=0&autoplay=\(auto ? 1 : 0)") else { return }
        videoAtual = id
        usandoPaginaMovel = false
        var req = URLRequest(url: url)
        // o YouTube passou a pedir de onde vem o player embutido
        req.setValue("https://painelhrv.app/", forHTTPHeaderField: "Referer")
        yt.load(req)
    }

    private func abrirPaginaMovel(_ id: String) {
        guard idValido(id), let url = URL(string: "https://m.youtube.com/watch?v=\(id)") else { return }
        usandoPaginaMovel = true
        yt.load(URLRequest(url: url))
    }

    // MARK: conta Google
    private func abrirLogin() {
        let tela = LoginViewController(conf: configuracao()) { [weak self] in
            guard let self = self else { return }
            self.atualizarConta()
            if let id = self.videoAtual { self.tocar(id) }
        }
        tela.modalPresentationStyle = .fullScreen
        present(tela, animated: true)
    }

    private func sairDaConta() {
        let cofre = WKWebsiteDataStore.default()
        let tipos = WKWebsiteDataStore.allWebsiteDataTypes()
        cofre.fetchDataRecords(ofTypes: tipos) { [weak self] registros in
            let alvo = registros.filter { r in ["google", "youtube"].contains { r.displayName.contains($0) } }
            cofre.removeData(ofTypes: tipos, for: alvo) {
                guard let self = self else { return }
                self.atualizarConta()
                if let id = self.videoAtual { self.tocar(id) }
            }
        }
    }

    /// Conta entrada = existe o cookie de login do YouTube/Google.
    private func atualizarConta() {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { [weak self] cookies in
            let logado = cookies.contains { c in
                (c.domain.hasSuffix("youtube.com") && (c.name == "LOGIN_INFO" || c.name == "SAPISID"))
                    || (c.domain.hasSuffix("google.com") && c.name == "SAPISID")
            }
            DispatchQueue.main.async {
                self?.web.evaluateJavaScript("window.ytConta && window.ytConta(\(logado))", completionHandler: nil)
            }
        }
    }

    // MARK: navegação
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === web { atualizarConta() }
    }

    // se o painel não abrir (servidor ainda subindo), tenta de novo
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === web else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.abrirPainel() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.allow); return }
        if webView === web {
            // link do painel para fora (ex.: "Abrir no app"): abre o app/site certo
            if navigationAction.targetFrame?.isMainFrame == true, url.host != "localhost" {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
            return
        }
        // janela do YouTube: fica só no YouTube/Google
        decisionHandler(dominioGoogle(url) || navigationAction.targetFrame?.isMainFrame == false ? .allow : .cancel)
    }

    // links que pedem janela nova (ex.: título do vídeo) são ignorados para não sair do painel
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        return nil
    }

    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return true }
}

func dominioGoogle(_ url: URL) -> Bool {
    if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { return true }
    let host = (url.host ?? "").lowercased()
    let dominios = ["youtube.com", "youtube-nocookie.com", "google.com", "google.com.br", "googlevideo.com", "ytimg.com",
                    "gstatic.com", "googleusercontent.com", "googleapis.com", "ggpht.com", "doubleclick.net", "youtu.be"]
    return dominios.contains { host == $0 || host.hasSuffix("." + $0) }
}

/// Tela de login do Google (vale para o YouTube do painel). Fecha sozinha quando o login termina.
final class LoginViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    private let conf: WKWebViewConfiguration
    private let aoFechar: () -> Void
    private var web: WKWebView!
    private var fechou = false
    private var passouPeloLogin = false

    init(conf: WKWebViewConfiguration, aoFechar: @escaping () -> Void) {
        self.conf = conf
        self.aoFechar = aoFechar
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("não usado") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.04, alpha: 1)

        let titulo = UILabel()
        titulo.text = "Entrar na conta Google · YouTube"
        titulo.textColor = UIColor(white: 0.9, alpha: 1)
        titulo.font = .systemFont(ofSize: 20, weight: .semibold)

        let botao = UIButton(type: .system)
        botao.setTitle("Concluir", for: .normal)
        botao.titleLabel?.font = .systemFont(ofSize: 19, weight: .semibold)
        botao.setTitleColor(UIColor(white: 0.05, alpha: 1), for: .normal)
        botao.backgroundColor = UIColor(white: 0.83, alpha: 1)
        botao.layer.cornerRadius = 26
        botao.contentEdgeInsets = UIEdgeInsets(top: 0, left: 28, bottom: 0, right: 28)
        botao.addTarget(self, action: #selector(fechar), for: .touchUpInside)

        web = WKWebView(frame: .zero, configuration: conf)
        web.customUserAgent = agenteSafari
        web.navigationDelegate = self
        web.uiDelegate = self

        for v in [titulo, botao, web!] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            titulo.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 26),
            titulo.centerYAnchor.constraint(equalTo: botao.centerYAnchor),
            botao.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -22),
            botao.topAnchor.constraint(equalTo: g.topAnchor, constant: 14),
            botao.heightAnchor.constraint(equalToConstant: 52),
            web.topAnchor.constraint(equalTo: botao.bottomAnchor, constant: 14),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        let endereco = "https://accounts.google.com/ServiceLogin?service=youtube&hl=pt-BR&continue=https%3A%2F%2Fm.youtube.com%2F"
        web.load(URLRequest(url: URL(string: endereco)!))
    }

    // depois de passar pela tela de senha e chegar no YouTube, o login terminou
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let host = webView.url?.host ?? ""
        if host.contains("accounts.google") { passouPeloLogin = true }
        if passouPeloLogin && host.hasSuffix("youtube.com") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.fechar() }
        }
    }

    // janelas novas do login abrem aqui mesmo
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    @objc private func fechar() {
        guard !fechou else { return }
        fechou = true
        dismiss(animated: true) { [aoFechar] in aoFechar() }
    }

    override var prefersStatusBarHidden: Bool { return true }
}

import Foundation
import Network

/// Faz dentro do app o que o painel_carro.py fazia no iPhone:
/// serve o painel e o carro 3D em http://localhost:8080 e responde
/// /dados (carro), /busca (pesquisa do YouTube) e /spotinfo (nome da playlist).
/// Só aceita conexões do próprio iPad (loopback).
class ServidorLocal {

    static let porta: UInt16 = 8080

    private let fila = DispatchQueue(label: "painel.servidor")
    private var listener: NWListener?
    private let pastaWeb: URL
    private let obd: OBDLeitor
    private let inicio = Date()

    init(obd: OBDLeitor) {
        self.obd = obd
        self.pastaWeb = Bundle.main.resourceURL!.appendingPathComponent("Web", isDirectory: true)
    }

    func iniciar() {
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.allowLocalEndpointReuse = true
        guard let porta = NWEndpoint.Port(rawValue: ServidorLocal.porta),
              let l = try? NWListener(using: params, on: porta) else { return }
        l.newConnectionHandler = { [weak self] c in self?.atender(c) }
        l.start(queue: fila)
        listener = l
    }

    // MARK: HTTP básico
    private func atender(_ c: NWConnection) {
        c.start(queue: fila)
        receber(c, acumulado: Data())
    }

    private func receber(_ c: NWConnection, acumulado: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] dados, _, fim, erro in
            guard let self = self else { return }
            var buf = acumulado
            if let d = dados { buf.append(d) }
            if let r = buf.range(of: Data("\r\n\r\n".utf8)) {
                let cab = String(data: buf.subdata(in: 0..<r.lowerBound), encoding: .utf8) ?? ""
                self.responder(c, cabecalho: cab)
            } else if erro != nil || fim || buf.count > 65536 {
                c.cancel()
            } else {
                self.receber(c, acumulado: buf)
            }
        }
    }

    private func enviar(_ c: NWConnection, status: String = "200 OK", tipo: String, corpo: Data, cache: Bool = false) {
        var cab = "HTTP/1.1 \(status)\r\n"
        cab += "Content-Type: \(tipo)\r\n"
        cab += "Content-Length: \(corpo.count)\r\n"
        cab += cache ? "Cache-Control: max-age=86400\r\n" : "Cache-Control: no-store\r\n"
        cab += "Access-Control-Allow-Origin: *\r\n"
        cab += "Connection: close\r\n\r\n"
        var resposta = Data(cab.utf8)
        resposta.append(corpo)
        c.send(content: resposta, completion: .contentProcessed { _ in c.cancel() })
    }

    private func enviarJSON(_ c: NWConnection, _ obj: Any) {
        let corpo = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        enviar(c, tipo: "application/json; charset=utf-8", corpo: corpo)
    }

    private func naoAchou(_ c: NWConnection) {
        enviar(c, status: "404 Not Found", tipo: "text/plain", corpo: Data("não encontrado".utf8))
    }

    private func responder(_ c: NWConnection, cabecalho: String) {
        let linha = cabecalho.components(separatedBy: "\r\n").first ?? ""
        let partes = linha.split(separator: " ")
        guard partes.count >= 2, partes[0] == "GET" else { naoAchou(c); return }
        let comps = URLComponents(string: "http://localhost" + String(partes[1]))
        let caminho = comps?.path ?? "/"
        let consulta = comps?.queryItems ?? []
        func param(_ nome: String) -> String { return consulta.first { $0.name == nome }?.value ?? "" }

        switch caminho {
        case "", "/", "/youtube", "/carro":
            arquivo(c, "index.html")
        case "/dados":
            enviarJSON(c, dadosDoCarro())
        case "/busca":
            let termo = param("q").trimmingCharacters(in: .whitespaces)
            if termo.isEmpty { enviarJSON(c, ["videos": []]); return }
            buscarYouTube(termo) { [weak self] videos, erro in
                if let e = erro { self?.enviarJSON(c, ["erro": e]) }
                else { self?.enviarJSON(c, ["videos": videos]) }
            }
        case "/spotinfo":
            spotInfo(param("url")) { [weak self] r in self?.enviarJSON(c, r) }
        default:
            arquivo(c, String(caminho.dropFirst()))
        }
    }

    // MARK: arquivos do painel (pasta Web dentro do app)
    private func arquivo(_ c: NWConnection, _ nome: String) {
        let limpo = nome.removingPercentEncoding ?? nome
        guard !limpo.contains("..") else { naoAchou(c); return }
        let url = pastaWeb.appendingPathComponent(limpo)
        guard let corpo = try? Data(contentsOf: url) else { naoAchou(c); return }
        let tipos = ["html": "text/html; charset=utf-8", "js": "application/javascript; charset=utf-8",
                     "glb": "model/gltf-binary", "png": "image/png", "json": "application/json", "css": "text/css"]
        let tipo = tipos[url.pathExtension.lowercased()] ?? "application/octet-stream"
        enviar(c, tipo: tipo, corpo: corpo, cache: url.pathExtension != "html")
    }

    // MARK: /dados — OBD-II ao vivo ou simulado (igual ao painel_carro.py)
    private func dadosDoCarro() -> [String: Any] {
        let (ao_vivo, lidos, status) = obd.leituraAtual()
        if ao_vivo {
            // valor que o carro não informar (ex.: combustível em alguns Honda) aparece como "—"
            func valor(_ chave: String) -> Any {
                if let x = lidos[chave] { return Int(x.rounded()) }
                return "—"
            }
            var d: [String: Any] = ["modo": "obd", "obd": status]
            d["velocidade"] = valor("velocidade")
            d["rpm"] = valor("rpm")
            d["temperatura"] = valor("temp_motor")
            d["combustivel"] = valor("combustivel")
            d["carga"] = valor("carga_motor")
            if let b = lidos["bateria"] { d["bateria"] = b }
            return d
        }
        let t = Date().timeIntervalSince(inicio)
        let vel = max(0, 60 + 45 * sin(t / 12.0) + Double.random(in: -2...2))
        return ["modo": "simulado", "obd": status,
                "velocidade": Int(vel.rounded()),
                "rpm": Int((800 + vel * 32 + Double.random(in: -60...60)).rounded()),
                "temperatura": Int(min(90, 25 + t * 1.5).rounded()),
                "combustivel": Int(max(5, 72 - t / 60).rounded())]
    }

    // MARK: /busca — pesquisa no YouTube sem chave (lê a página de resultados)
    private func buscarYouTube(_ termo: String, pronto: @escaping ([[String: String]], String?) -> Void) {
        var comps = URLComponents(string: "https://www.youtube.com/results")!
        comps.queryItems = [URLQueryItem(name: "hl", value: "pt-BR"), URLQueryItem(name: "gl", value: "BR"),
                            URLQueryItem(name: "search_query", value: termo)]
        var pedido = URLRequest(url: comps.url!, timeoutInterval: 12)
        pedido.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
                        forHTTPHeaderField: "User-Agent")
        pedido.setValue("pt-BR,pt;q=0.9", forHTTPHeaderField: "Accept-Language")
        URLSession.shared.dataTask(with: pedido) { dados, _, erro in
            guard let dados = dados, let pagina = String(data: dados, encoding: .utf8) else {
                pronto([], erro?.localizedDescription ?? "sem internet"); return
            }
            guard let json = ServidorLocal.extrairYtInitialData(pagina) else {
                pronto([], "resposta do YouTube em formato inesperado"); return
            }
            var lista: [[String: String]] = []
            ServidorLocal.acharVideos(json, &lista)
            var vistos = Set<String>(), unicos: [[String: String]] = []
            for v in lista where !vistos.contains(v["id"] ?? "") {
                vistos.insert(v["id"] ?? ""); unicos.append(v)
                if unicos.count == 24 { break }
            }
            pronto(unicos, nil)
        }.resume()
    }

    static func extrairYtInitialData(_ pagina: String) -> Any? {
        let marcas = ["var ytInitialData = ", "window[\"ytInitialData\"] = ", "window['ytInitialData'] = "]
        for m in marcas {
            guard let ini = pagina.range(of: m) else { continue }
            guard let fim = pagina.range(of: "</script>", range: ini.upperBound..<pagina.endIndex) else { continue }
            var trecho = String(pagina[ini.upperBound..<fim.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if trecho.hasSuffix(";") { trecho.removeLast() }
            if let d = trecho.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: d) { return obj }
        }
        return nil
    }

    private static func texto(_ campo: Any?) -> String {
        guard let c = campo as? [String: Any] else { return "" }
        if let s = c["simpleText"] as? String { return s }
        let runs = c["runs"] as? [[String: Any]] ?? []
        return runs.compactMap { $0["text"] as? String }.joined()
    }

    static func acharVideos(_ no: Any, _ saida: inout [[String: String]]) {
        if let d = no as? [String: Any] {
            if let v = d["videoRenderer"] as? [String: Any], let id = v["videoId"] as? String {
                saida.append(["id": id, "titulo": texto(v["title"]), "canal": texto(v["ownerText"]),
                              "duracao": texto(v["lengthText"])])
            }
            for valor in d.values { acharVideos(valor, &saida) }
        } else if let l = no as? [Any] {
            for item in l { acharVideos(item, &saida) }
        }
    }

    // MARK: /spotinfo — título e capa de um link do Spotify
    private func spotInfo(_ link: String, pronto: @escaping ([String: Any]) -> Void) {
        guard link.hasPrefix("https://open.spotify.com/") else { pronto(["erro": "link inválido"]); return }
        var comps = URLComponents(string: "https://open.spotify.com/oembed")!
        comps.queryItems = [URLQueryItem(name: "url", value: link)]
        URLSession.shared.dataTask(with: comps.url!) { dados, _, erro in
            guard let dados = dados,
                  let info = (try? JSONSerialization.jsonObject(with: dados)) as? [String: Any] else {
                pronto(["erro": erro?.localizedDescription ?? "falhou"]); return
            }
            pronto(["title": info["title"] as? String ?? "", "thumbnail_url": info["thumbnail_url"] as? String ?? ""])
        }.resume()
    }
}

import Foundation
import CoreBluetooth

protocol OBDDelegate: AnyObject {  // opcional: o painel lê os dados pelo servidor interno (/dados)
    func obdDados(_ dados: [String: Double])
    func obdStatus(_ texto: String)
}

/// Conversa direto com o adaptador ELM327 Bluetooth 4.0 (BLE).
/// Procura o adaptador, configura e lê velocidade, rotação, temperatura,
/// combustível, carga do motor e tensão da bateria em ciclo.
class OBDLeitor: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {

    weak var delegate: OBDDelegate?

    private var central: CBCentralManager?
    private var perif: CBPeripheral?
    private var escrita: CBCharacteristic?
    private var buffer = ""
    private var ultimoCmd = ""
    private var ultimoEnvio = Date()
    private var aguardando = false
    private var emInicio = true
    private var passo = 0
    private var dados: [String: Double] = [:]
    private var vigia: Timer?
    private var configurado = false

    // último retrato completo dos dados, lido pelo servidor interno em outra fila
    private let trava = NSLock()
    private var retrato: [String: Double] = [:]
    private var ultimaLeitura: Date?
    private var statusTexto = "procurando OBD…"

    /// (ao vivo?, dados, texto de status) — seguro para chamar de qualquer fila
    func leituraAtual() -> (Bool, [String: Double], String) {
        trava.lock(); defer { trava.unlock() }
        let vivo = ultimaLeitura.map { Date().timeIntervalSince($0) < 3 } ?? false
        return (vivo && !retrato.isEmpty, retrato, statusTexto)
    }

    private func informar(_ texto: String) {
        trava.lock(); statusTexto = texto; trava.unlock()
        delegate?.obdStatus(texto)
    }

    // Serviços usados pelos adaptadores BLE mais comuns
    private let servicos = [CBUUID(string: "FFF0"), CBUUID(string: "FFE0"), CBUUID(string: "18F0")]
    private let nomesOBD = ["OBD", "ELM", "VLINK", "V-LINK", "VGATE", "ICAR", "KONNWEI", "VEEPEAK"]

    private let inicio = ["ATZ", "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0"]
    private let ciclo = ["010D", "010C", "0105", "012F", "0104", "ATRV"]

    func iniciar() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else {
            procurar()
        }
        if vigia == nil {
            vigia = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.conferir() }
        }
    }

    func procurar() {
        guard let c = central, c.state == .poweredOn else { return }
        if let p = perif { c.cancelPeripheralConnection(p) }
        perif = nil
        escrita = nil
        configurado = false
        informar("procurando OBD…")
        c.scanForPeripherals(withServices: nil, options: nil)
    }

    private func reagendar() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.procurar() }
    }

    // Se o adaptador não responder em 3 s, segue para o próximo comando
    private func conferir() {
        // conectou em algo que não é o OBD: volta a procurar
        if perif != nil && !configurado && Date().timeIntervalSince(ultimoEnvio) > 8 {
            procurar()
            return
        }
        if aguardando && Date().timeIntervalSince(ultimoEnvio) > 3 {
            buffer = ""
            aguardando = false
            proximo()
        }
    }

    // MARK: Central
    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn { procurar() } else { informar("Bluetooth desligado") }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi RSSI: NSNumber) {
        let nome = (p.name ?? (ad[CBAdvertisementDataLocalNameKey] as? String) ?? "").uppercased()
        let uuids = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let pareceOBD = nomesOBD.contains { nome.contains($0) } || uuids.contains { servicos.contains($0) }
        guard pareceOBD else { return }
        c.stopScan()
        perif = p
        p.delegate = self
        informar("conectando \(nome)…")
        ultimoEnvio = Date()
        c.connect(p, options: nil)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        ultimoEnvio = Date()
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        reagendar()
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        aguardando = false
        configurado = false
        dados = [:]
        informar("OBD desconectado")
        reagendar()
    }

    // MARK: Periférico
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] where servicos.contains(s.uuid) {
            p.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] {
            if ch.properties.contains(.notify) || ch.properties.contains(.indicate) {
                p.setNotifyValue(true, for: ch)
            }
            if escrita == nil && (ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse)) {
                escrita = ch
            }
        }
        if escrita != nil && !configurado {
            configurado = true
            emInicio = true
            passo = 0
            informar("configurando OBD…")
            // pequena pausa para as notificações ficarem ativas
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.proximo() }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let v = ch.value, let s = String(data: v, encoding: .ascii) else { return }
        buffer += s
        if buffer.contains(">") {
            let resposta = buffer.replacingOccurrences(of: ">", with: "")
            buffer = ""
            tratar(resposta, cmd: ultimoCmd)
            aguardando = false
            proximo()
        }
    }

    // MARK: Comandos
    private func enviar(_ cmd: String) {
        guard let p = perif, let ch = escrita, let d = (cmd + "\r").data(using: .ascii) else { return }
        ultimoCmd = cmd
        ultimoEnvio = Date()
        aguardando = true
        let tipo: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(d, for: ch, type: tipo)
    }

    private func proximo() {
        if emInicio {
            if passo < inicio.count {
                enviar(inicio[passo]); passo += 1
                return
            }
            emInicio = false
            passo = 0
            informar("● ao vivo")
        }
        if passo >= ciclo.count {
            passo = 0
            trava.lock(); retrato = dados; ultimaLeitura = Date(); trava.unlock()
            delegate?.obdDados(dados)
            // ~3 leituras completas por segundo, sem sobrecarregar o adaptador
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, !self.aguardando else { return }
                self.proximo()
            }
            return
        }
        enviar(ciclo[passo]); passo += 1
    }

    private func tratar(_ resposta: String, cmd: String) {
        let limpo = resposta.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")

        if cmd == "ATRV" {
            let num = limpo.replacingOccurrences(of: "V", with: "")
            if let v = Double(num) { dados["bateria"] = v }
            return
        }
        guard cmd.hasPrefix("01") else { return }
        let pid = String(cmd.dropFirst(2))
        guard let faixa = limpo.range(of: "41" + pid) else { return }   // ex.: 410D3C
        let resto = String(limpo[faixa.upperBound...])
        let bytes = stride(from: 0, to: resto.count - 1, by: 2).compactMap { i -> Double? in
            let ini = resto.index(resto.startIndex, offsetBy: i)
            let fim = resto.index(ini, offsetBy: 2)
            return UInt8(resto[ini..<fim], radix: 16).map { Double($0) }
        }
        guard let a = bytes.first else { return }
        switch pid {
        case "0D": dados["velocidade"] = a
        case "0C": if bytes.count > 1 { dados["rpm"] = (a * 256 + bytes[1]) / 4 }
        case "05": dados["temp_motor"] = a - 40
        case "2F": dados["combustivel"] = a * 100 / 255
        case "04": dados["carga_motor"] = a * 100 / 255
        default: break
        }
    }
}

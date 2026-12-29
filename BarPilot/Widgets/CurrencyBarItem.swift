//
//  CurrencyBarItem.swift
//  BarPilot
//
//  Created by Daniel Apatin on 18.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa

class CurrencyBarItem: CustomButtonTouchBarItem {
    private static let symbols: [String: String] = [
        "USD": "$", "EUR": "€", "RUB": "₽", "JPY": "¥", "GBP": "₤",
        "CAD": "$", "KRW": "₩", "CNY": "¥", "AUD": "$", "BRL": "R$",
        "IDR": "Rp", "MXN": "$", "SGD": "$", "BTC": "฿", "LTC": "Ł",
        "ETH": "Ξ", "SOL": "◎", "DOT": "●", "DOGE": "Ð", "XMR": "ɱ",
        "ADA": "₳", "PLN": "zł", "UAH": "₴",
    ]
    private static let decimals: [String: Int] = [
        "USD": 4, "EUR": 4, "RUB": 2, "JPY": 2, "GBP": 4,
        "CAD": 4, "KRW": 4, "CNY": 4, "AUD": 4, "BRL": 4,
        "IDR": 1, "MXN": 2, "SGD": 4, "CHF": 4, "BTC": 3,
        "LTC": 2, "ETH": 2, "DOT": 3, "DOGE": 4, "ADA": 3,
        "USDT": 3,
    ]

    private var request: URLSessionDataTask?
    private var timer: Timer?
    private let prefix: String
    private let postfix: String
    private let from: String
    private let to: String
    private let decimal: Int
    private let full: Bool
    private var oldValue: Double?

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, from: String, to: String, full: Bool) {
        self.from = from
        self.to = to
        self.full = full
        prefix = Self.symbols[from] ?? from
        postfix = Self.symbols[to] ?? to
        decimal = Self.decimals[to] ?? 2

        super.init(identifier: identifier, title: "⏳")
        showLoadingPlaceholder()

        timer = Timer.widgetTimer(every: max(10, interval)) { [weak self] in
            self?.updateCurrency()
        }
        updateCurrency()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        request?.cancel()
        timer?.invalidate()
    }

    private func updateCurrency() {
        var components = URLComponents(string: "https://api.coinbase.com/v2/exchange-rates")
        components?.queryItems = [URLQueryItem(name: "currency", value: from)]
        guard let url = components?.url else { return }

        request?.cancel()
        request = URLSession.shared.dataTask(with: URLRequest(url: url)) { [weak self] data, _, error in
            guard let self, error == nil, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let dataObject = json["data"] as? [String: Any],
                  let rates = dataObject["rates"] as? [String: Any],
                  let rawRate = rates[self.to] as? String,
                  let value = Double(rawRate), value.isFinite else { return }

            DispatchQueue.main.async {
                self.setCurrency(value: value)
            }
        }
        request?.resume()
    }

    private func setCurrency(value: Double) {
        var color = NSColor.white
        if let oldValue {
            if oldValue < value {
                color = .green
            } else if oldValue > value {
                color = .red
            }
        }
        oldValue = value

        let title: String
        if full {
            let formatted = String(format: "%.*f", decimal, value)
            title = "\(prefix)\(postfix)‣\(formatted)"
        } else {
            title = String(format: "%@%.2f", prefix, value)
        }

        let font = NSFont.systemFont(ofSize: 15)
        let newTitle = NSMutableAttributedString(
            string: title,
            attributes: [.foregroundColor: color, .font: font, .baselineOffset: 1]
        )
        newTitle.setAlignment(.center, range: NSRange(location: 0, length: newTitle.length))
        attributedTitle = newTitle
    }
}

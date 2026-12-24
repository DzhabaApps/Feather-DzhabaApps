//
//  StatusViewModel.swift
//  Feather
//
//  Created by samara on 24.04.2025.
//

import Foundation
import Combine
import IDeviceSwift

extension InstallerStatusViewModel {
	var statusImage: String {
		switch status {
		case .none: "archivebox.fill"
		case .ready: "app.gift"
		case .sendingManifest, .sendingPayload: "paperplane.fill"
		case .installing: "square.and.arrow.down"
		case .completed: "app.badge.checkmark"
		case .broken: "exclamationmark.triangle.fill"
		}
	}
	
	var statusLabel: String {
		switch status {
		case .none: "Готовим приложение"
		case .ready: "Готово к установке"
		case .sendingManifest: "Запрашиваем установку"
		case .sendingPayload: "Передаём приложение iPhone"
		case .installing: "Устанавливаем"
		case .completed: "Передача завершена"
		case .broken: "Не удалось установить"
		}
	}
}

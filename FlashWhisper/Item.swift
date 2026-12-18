//
//  Item.swift
//  FlashWhisper
//
//  Created by Inyoung on 12/18/26.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}

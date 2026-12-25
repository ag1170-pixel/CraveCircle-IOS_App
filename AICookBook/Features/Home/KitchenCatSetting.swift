//
//  KitchenCatSetting.swift
//  AICookBook
//
//  Created by CraveCircle team.
//
//  The kitchen cat (Home and Grocery) is off unless someone turns it on in Profile (owner call
//  2026-12-25). One key and one default, read by every screen, so they can never disagree.
//

enum KitchenCat {
    static let key = "kitchen_cat_enabled"
    static let onByDefault = false
}

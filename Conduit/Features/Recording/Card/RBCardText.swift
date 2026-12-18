//
//  RBCardText.swift
//  Conduit
//
//  方案 51：A5 录音卡的用户可见文案（错误说明、状态标题）。
//  集中一处，避免显示属性里散落中文字面量（l10n 检查器要求）。
//

import Foundation

enum RBCardText {
    static func c01(_ a0: String, _ a1: String) -> String { "收到 \(a0) 字节，超过标称 \(a1) 字节；已停止。" }
    static func c02(_ a0: String, _ a1: String) -> String { "续传位置 \(a0) 与本地文件大小 \(a1) 不一致，已停止。" }
    static let c03 = "下载写入已结束。"
    static func c04(_ a0: String) -> String { "写入本地文件失败：\(a0)" }
    static let c05 = "连接已断开，重连后继续"
    static func c06(_ a0: String) -> String { "空间不足，需至少 \(a0)；请先清理本机空间" }
    static let c07 = "卡片上找不到这个文件，可能已被删除"
    static let c08 = "续传位置失效，需要从头取回"
    static let c09 = "卡片还在结束上一次取回，稍后自动重试"
    static let c10 = "已从 Mac 永久删除，不能重传"
    static let c11 = "取回中断，已取回部分保留；可重试"
    static let c12 = "等待 Mac 确认帧长后自动入库"
    static let c13 = "本机入库服务未就绪，稍后重试"
    static let c14 = "没有待取回的文件"
    static func c15(_ a0: String, _ a1: String) -> String { "正在取回 \(a0)/\(a1))" }
    static func c16(_ a0: String) -> String { "找不到原始文件 \(a0)，请重新取回" }
    static let c17 = "原始文件是空的，请重新取回"
    static func c18(_ a0: String, _ a1: String) -> String { "原始字节数 \(a0) 不是帧长 \(a1) 的整数倍，不能封装" }
    static func c19(_ a0: String, _ a1: String) -> String { "第 \(a0) 帧校验失败：\(a1)" }
    static func c20(_ a0: String) -> String { "缺少 \(a0) 的卡片元数据，无法入库" }
    static func c21(_ a0: String) -> String { "\(a0) 的卡片元数据损坏，无法入库" }
    static func c22(_ a0: String) -> String { "\(a0) 的入库副本损坏，无法入库" }
    static func c23(_ a0: String) -> String { "Ogg 写入失败：\(a0)" }
    static func c24(_ a0: String) -> String { "写入录音索引失败：\(a0)" }
    static let c25 = "手机"
    static let c26 = "录音卡"
    static let c27 = "未取回"
    static let c28 = "取回中"
    static let c29 = "已取回"
    static let c30 = "取回失败"
    static let c31 = "连接已断开，重连后继续"
    static let c32 = "续传位置超出文件大小。"
    static let c33 = "卡片还在结束上一次取回，请稍后重试。"
    static let c34 = "启动恢复尚未配置，请稍后重试。"
    static func c35(_ a0: String) -> String { "启动恢复失败：\(a0)" }
    static let c36 = "空 Opus 包，无法封装"
    static func c37(_ a0: String) -> String { "Opus 包非法：\(a0)" }
    static let c38 = "Opus 包过大，单页装不下"
    static let c39 = "Ogg 已结束，不能继续写"
    static let c40 = "待取回"
    static let c41 = "没有发现录音卡。请确认卡片已开机、在附近。"
    static let c42 = "当前构建未包含录音卡蓝牙模块。"
    static let c43 = "上一次卡录音可能还在继续，请先点停止或在卡上按停止。"
    static let c44 = "手机正在录音，请先停止手机录音"
    static let c45 = "无法开始卡片录音，请重连后再试。"
    static let c46 = "暂停失败，卡片可能已断开。"
    static let c47 = "继续失败，卡片可能已断开。"
    static let c48 = "停止失败，卡片上的录音可能仍在继续。"
    static let c49 = "卡片元数据缺少原始文件名，无法入库。"
    static let c50 = "这个文件已在本机，无需重新取回。"
    static let c51 = "卡片没有返回状态，请重连后再试。"
    static let c52 = "已连上录音卡，但卡片没有返回状态；可能还在收尾上一次传输，稍后点刷新列表。"
}

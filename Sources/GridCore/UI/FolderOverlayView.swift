// Copyright (C) 2026 Thunder
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// 文件夹展开视图。覆盖在网格之上，不另开窗口。
struct FolderOverlayView: View {
    let folder: Folder
    @ObservedObject var viewModel: GridViewModel
    var onClose: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 20), count: 6)

    var body: some View {
        ZStack {
            Color.black.opacity(0.35)
                .contentShape(Rectangle())
                .onTapGesture { onClose() }

            VStack(spacing: 20) {
                HStack {
                    Text(viewModel.folderTitle(folder))
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("返回") { onClose() }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        // interactive 玻璃会截掉按钮第一下点击，保持纯装饰
                        .gridGlass(in: Capsule())
                }

                let members = viewModel.members(of: folder)
                if members.isEmpty {
                    Text("文件夹是空的")
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 22) {
                        ForEach(members) { app in
                            VStack(spacing: 7) {
                                AppIconView(app: app, size: 72)
                                Text(app.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(width: 108, height: 100)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                viewModel.launch(app)
                                onClose()
                            }
                        }
                    }
                }
            }
            .padding(34)
            .frame(width: 860)
            .gridGlass(
                in: RoundedRectangle(cornerRadius: 28, style: .continuous),
                tint: Color(red: 0.10, green: 0.16, blue: 0.28).opacity(0.12)
            )
            .shadow(color: .black.opacity(0.35), radius: 40, y: 18)
        }
    }
}

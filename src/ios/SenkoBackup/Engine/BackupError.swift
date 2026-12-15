import Foundation

/// Every way a backup or restore can stop, by purpose. Messages are localised
/// at the point they are shown.
enum BackupError: LocalizedError, Equatable {
    /// Not a ZIP, truncated, an unsafe entry path or an unsupported method.
    case cannotReadPackage(String)
    case missingManifest
    case unreadablePackage(String)
    case incompatibleFormat(found: String, supported: String)
    case integrityFailed(count: Int, firstPaths: [String])
    case insufficientSpace(neededBytes: Int64, availableBytes: Int64)
    case passphraseRequired
    case credentialsNeedPassphrase
    case unsupportedScheme(String)
    case unsupportedKDF(String)
    case incorrectPassphrase
    case memberDamaged(String)
    case manifestTampered
    case undeclaredEncryption
    case busy(isRestore: Bool)
    case cancelled
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .cannotReadPackage(let detail):
            return String(format: AppLocalized("Cannot read backup package: %@"), detail)
        case .missingManifest:
            return AppLocalized("This file is not a Senko backup: it has no manifest.")
        case .unreadablePackage(let detail):
            return String(format: AppLocalized("The backup package is unreadable: %@"), detail)
        case .incompatibleFormat(let found, let supported):
            return String(format: AppLocalized("This backup was written in format %1$@; this app supports %2$@. Please update Senko."), found, supported)
        case .integrityFailed(let count, let paths):
            return String(format: AppLocalized("The backup is damaged: %1$lld file(s) failed verification (%2$@)."),
                          Int64(count), paths.joined(separator: ", "))
        case .insufficientSpace(let needed, let available):
            return String(format: AppLocalized("Restoring needs about %1$@, but only %2$@ is available."),
                          ByteCountFormatter.string(fromByteCount: needed, countStyle: .file),
                          ByteCountFormatter.string(fromByteCount: available, countStyle: .file))
        case .passphraseRequired:
            return AppLocalized("This backup is encrypted. Enter its passphrase to restore.")
        case .credentialsNeedPassphrase:
            return AppLocalized("Refusing to export credentials without a passphrase.")
        case .unsupportedScheme(let scheme):
            return String(format: AppLocalized("This backup uses an unsupported encryption scheme (%@). Please update Senko."), scheme)
        case .unsupportedKDF(let alg):
            return String(format: AppLocalized("This backup uses an unsupported key derivation (%@). Please update Senko."), alg)
        case .incorrectPassphrase:
            return AppLocalized("Incorrect passphrase.")
        case .memberDamaged(let path):
            return String(format: AppLocalized("Part of the backup is damaged or was tampered with: %@"), path)
        case .manifestTampered:
            return AppLocalized("The backup's manifest failed authentication and may have been modified.")
        case .undeclaredEncryption:
            return AppLocalized("This backup contains encrypted content but its manifest declares none.")
        case .busy(let isRestore):
            return isRestore ? AppLocalized("A restore is already in progress.") : AppLocalized("A backup is already in progress.")
        case .cancelled:
            return AppLocalized("Stopped.")
        case .writeFailed(let detail):
            return String(format: AppLocalized("Could not write the backup: %@"), detail)
        }
    }
}

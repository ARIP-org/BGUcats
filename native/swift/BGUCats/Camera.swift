import SwiftUI
import UIKit

/// The system's camera, for Scan a cat's photos and for the profile photo.
/// iOS asks for it the first time, with the one sentence in the project's
/// Info.plist keys; neither screen asks anything else.
struct CameraView: UIViewControllerRepresentable {
    /// The front camera first, when the phone has one (the profile photo);
    /// otherwise the system's own choice, the back one (a cat).
    var front = false
    let took: (UIImage) -> Void
    /// Closed with no photo ("Cancel"); `close` follows it, as it follows
    /// a photo taken.
    var cancelled: () -> Void = {}
    let close: () -> Void

    /// Whether this phone has a camera at all: the simulator has none.
    static var available: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        if front && UIImagePickerController.isCameraDeviceAvailable(.front) {
            picker.cameraDevice = .front
        }
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraView

        init(_ parent: CameraView) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.took(image)
            } else {
                parent.cancelled()
            }
            parent.close()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.cancelled()
            parent.close()
        }
    }
}

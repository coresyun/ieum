import Foundation

/// 복사한 글자를 보낼지 정한다. 내용은 기록에 남기지 않는다.
struct ClipPolicy {
    /// 지금 양쪽 컴퓨터가 같이 가진 글자.
    private var shared: String?

    mutating func shouldSend(text: String?, concealed: Bool) -> Bool {
        guard let t = text, !t.isEmpty, !concealed, t != shared, t.utf8.count <= Wire.maxClip else { return false }
        shared = t
        return true
    }

    mutating func didReceive(text: String) { shared = text }
    /// 글자가 아닌 것(사진)이 오갔다. 같은 글자를 다시 복사하면 다시 보내야 한다.
    mutating func forget() { shared = nil }
}

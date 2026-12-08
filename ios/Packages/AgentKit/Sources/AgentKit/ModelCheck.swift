extension ModelRole {
    /// Sends one small request that proves `endpoint` can fill this role: the server answers, it accepts the key,
    /// it knows the model, and the model takes an image. Throws an error whose description says what is wrong.
    public func check(_ endpoint: Endpoint, transport: any HTTPTransport = URLSessionTransport()) async throws {
        throw PhoneError("the check of the \(title) is not built yet")
    }
}

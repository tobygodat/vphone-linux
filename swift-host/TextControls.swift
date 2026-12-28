extension Button {
    @_spi(Resources) public init(title: Text, action: @escaping () -> Void) {
        self.init(body: Self.styled(role: nil, label: title.body, action: action))
    }
}

extension Toggle {
    @_spi(Resources) public init(title: Text, isOn: Binding<Bool>) {
        self.init(title.body, nil, isOn: isOn)
    }
}

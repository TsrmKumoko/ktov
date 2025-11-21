import webview


def main():
    window = webview.create_window(
        title='Monitor Preview',
        url='http://localhost:5173',
        width=1280,
        height=800,
        resizable=True,
    )
    webview.start(debug=True)


if __name__ == '__main__':
    main()
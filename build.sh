#!/bin/bash

# 构建脚本 - 用于构建前端和后端项目
set -e  # 遇到错误时退出

echo "🚀 Starting build process..."

# 全局端口配置（可通过环境变量覆盖），用于生成 start.sh 的固定端口
PORT="${PORT:-3003}"
BASE_URL="http://localhost:${PORT}"

# 1. 创建build目录
echo "📁 Creating build directory..."
rm -rf build
mkdir -p build

# 2. 构建前端项目
echo "🎨 Building frontend project..."
cd frontend
echo "  - Installing frontend dependencies..."
npm install
echo "  - Building frontend..."
npm run build
echo "  - Embedding frontend files into backend resources..."
mkdir -p ../backend/src/main/resources/static
rm -rf ../backend/src/main/resources/static/*
cp -r dist/* ../backend/src/main/resources/static/
cd ..

# 3. 编译后端项目
echo "⚙️  Compiling backend project..."
cd backend
echo "  - Cleaning previous builds..."
./gradlew clean
echo "  - Building fat jar..."
./gradlew buildFatJar
echo "  - Collecting jar file..."
JAR_PATH=$(ls build/libs/*-all.jar | head -n 1)
if [ -z "$JAR_PATH" ]; then
  echo "❌ Fat jar not found in build/libs"
  exit 1
fi
echo "  - Copying jar file to build directory..."
cp "$JAR_PATH" ../build/
cd ..

# 4. 创建start.sh脚本
echo "📝 Creating start script..."
# 先生成模板文件，使用占位符 __PORT__，随后替换为实际端口以保持 start.sh 写死端口
cat > build/start.sh.tmpl << 'EOF'
#!/bin/bash

# 启动脚本 - 检查环境并启动应用
set -e

# 统一工作目录为脚本所在目录，避免从其他目录调用导致找不到 JAR
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

echo "🔍 Checking runtime environment..."

# 检查JDK是否安装
check_jdk() {
    if command -v java >/dev/null 2>&1; then
        JAVA_VERSION=$(java -version 2>&1 | head -n 1 | cut -d'"' -f2)
        echo "✅ Found Java: $JAVA_VERSION"
        return 0
    else
        echo "❌ Java runtime environment not found"
        echo "Please install JDK 11 or higher"
        echo "macOS: brew install openjdk@11"
        echo "Ubuntu: sudo apt install openjdk-11-jdk"
        echo "Windows: Please download and install JDK from Oracle official website"
        exit 1
    fi
}

# 端口占用检查
check_port() {
    local port=__PORT__
    echo "🔎 Checking port $port availability..."
    if command -v lsof >/dev/null 2>&1; then
        local lines
        lines=$(lsof -i tcp:$port -sTCP:LISTEN -P -n 2>/dev/null || true)
        if [ -n "$lines" ]; then
            echo "❌ Port $port is already in use by:"
            echo "$lines"
            echo "Please stop the process above or change the port and rebuild."
            exit 1
        fi
    elif command -v nc >/dev/null 2>&1; then
        if nc -z localhost $port >/dev/null 2>&1; then
            echo "❌ Port $port appears to be occupied"
            exit 1
        fi
    else
        if curl -s -m 1 http://localhost:$port/ >/dev/null 2>&1; then
            echo "❌ Port $port appears to be occupied"
            exit 1
        fi
    fi
    echo "✅ Port $port is free"
}

# 检查并启动浏览器
start_browser() {
    local url="http://localhost:__PORT__"
    local browser_found=false
    
    echo "🌐 Checking available browsers..."
    
    # 检查Chrome
    if command -v google-chrome >/dev/null 2>&1; then
        echo "✅ Found Google Chrome"
        google-chrome --kiosk "$url" &
        browser_found=true
    elif command -v chrome >/dev/null 2>&1; then
        echo "✅ Found Chrome"
        chrome --kiosk "$url" &
        browser_found=true
    # macOS上的Chrome
    elif [[ "$OSTYPE" == "darwin"* ]] && [[ -d "/Applications/Google Chrome.app" ]]; then
        echo "✅ Found Google Chrome (macOS)"
        open -a "Google Chrome" --args --kiosk "$url" &
        browser_found=true
    # 检查Chromium
    elif command -v chromium >/dev/null 2>&1; then
        echo "✅ Found Chromium"
        chromium --kiosk "$url" &
        browser_found=true
    elif command -v chromium-browser >/dev/null 2>&1; then
        echo "✅ Found Chromium Browser"
        chromium-browser --kiosk "$url" &
        browser_found=true
    # 检查Firefox
    elif command -v firefox >/dev/null 2>&1; then
        echo "✅ Found Firefox"
        firefox --kiosk "$url" &
        browser_found=true
    # macOS上的Firefox
    elif [[ "$OSTYPE" == "darwin"* ]] && [[ -d "/Applications/Firefox.app" ]]; then
        echo "✅ Found Firefox (macOS)"
        open -a "Firefox" --args --kiosk "$url" &
        browser_found=true
    fi
    
    if [ "$browser_found" = false ]; then
        echo "⚠️  No supported browsers found (Chrome, Chromium, Firefox)"
        echo "Please manually open browser and visit: $url"
    else
        echo "🚀 Browser will open in kiosk mode"
        sleep 2  # 等待浏览器启动
    fi
}

# 清理函数 - 正确关闭后端服务和浏览器
cleanup() {
    echo ""
    echo "🛑 Stopping services..."
    
    # 关闭后端服务
    if [ ! -z "$BACKEND_PID" ]; then
        echo "🔄 Closing backend service (PID: $BACKEND_PID)..."
        kill $BACKEND_PID 2>/dev/null
        sleep 2
        # 强制关闭如果还在运行
        kill -9 $BACKEND_PID 2>/dev/null
    fi
    
    # 关闭浏览器进程
    echo "🔄 Closing browser processes..."
    if [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        pkill -f "Google Chrome.*--kiosk" 2>/dev/null
        pkill -f "chrome.*--kiosk" 2>/dev/null
        pkill -f "Firefox.*--kiosk" 2>/dev/null
    else
        # Linux
        pkill -f "google-chrome.*--kiosk" 2>/dev/null
        pkill -f "chrome.*--kiosk" 2>/dev/null
        pkill -f "chromium.*--kiosk" 2>/dev/null
        pkill -f "firefox.*--kiosk" 2>/dev/null
    fi
    
    echo "✅ Services stopped successfully"
    exit 0
}

# 启动后端服务
start_backend() {
    echo "🚀 Starting backend service..."
    JAR_FILE=$(ls *-all.jar | head -n 1)
    if [ -z "$JAR_FILE" ]; then
        echo "❌ Failed to find fat jar file (*-all.jar)"
        exit 1
    fi
    echo "Launching file: $JAR_FILE"
    java -jar "$JAR_FILE" &
    BACKEND_PID=$!
    echo "Backend service PID: $BACKEND_PID"
    
    # 第一次等待和检查
    echo "⏳ Waiting for service to start..."
    sleep 5
    
    # 第一次检查服务是否启动成功
    if curl -s http://localhost:__PORT__/ >/dev/null 2>&1; then
        echo "✅ Backend service started successfully"
        return 0
    else
        echo "⚠️  First check failed, waiting for next check..."
        sleep 5
        
        # 第二次检查
        if curl -s http://localhost:__PORT__/ >/dev/null 2>&1; then
            echo "✅ Backend service started successfully"
            return 0
        else
            echo "❌ Backend service startup failed (timeout)"
            return 1
        fi
    fi
}

# 主函数
main() {
    echo "🎯 Ktov Application Launcher"
    echo "=========================="
    
    # 检查JDK
    check_jdk
    # 检查端口
    check_port
    
    # 启动后端
    if start_backend; then
        # 启动浏览器
        start_browser
        
        echo ""
        echo "🎉 Application started successfully!"
        echo "🛑 Press Ctrl+C to stop services"
        echo ""
        
        # 设置信号处理，调用cleanup函数
        trap cleanup INT TERM
        wait $BACKEND_PID
    else
        echo "❌ Backend service startup failed"
        cleanup
        exit 1
    fi
}

# 运行主函数
main "$@"
EOF

# 将模板中的占位符替换为实际端口，并生成最终的 start.sh（内容为硬编码端口）
sed "s/__PORT__/${PORT}/g" build/start.sh.tmpl > build/start.sh
rm -f build/start.sh.tmpl

# 给start.sh添加执行权限
chmod +x build/start.sh

echo ""
echo "✅ Build completed successfully!"
echo "📦 Build files location:"
echo "  - Fat jar: build/*-all.jar"
echo "  - Start script: build/start.sh"
echo ""
echo "🚀 Run the application:"
echo "  cd build && ./start.sh"
echo ""
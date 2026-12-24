using System.IO;
using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace MdPad;

// 실행 중인 MdPad 창과 로컬 MCP 서버(MdPad.Mcp)가 Named Pipe로 주고받는 요청·응답.
// 한 줄 JSON 요청 → 한 줄 JSON 응답으로 단순하게 유지한다.
sealed record BridgeRequest(
    string Action,
    string? Path = null,
    string? Text = null,
    string? Mode = null,
    bool SplitPane = false,
    bool Force = false,
    string? Heading = null);

sealed record BridgeDocumentSummary(string? Path, string Name, bool IsDirty, bool IsCurrent);

sealed record BridgeResponse
{
    public bool Ok { get; init; }
    public string? Error { get; init; }
    public string? Message { get; init; }
    public string? Path { get; init; }
    public string? Name { get; init; }
    public bool IsDirty { get; init; }
    public bool IsImage { get; init; }
    public bool IsNarrowed { get; init; }
    public string? Newline { get; init; }
    public int CaretOffset { get; init; }
    public int SelectionStart { get; init; }
    public int SelectionLength { get; init; }
    public string? SelectedText { get; init; }
    public string? Content { get; init; }
    public int TextLength { get; init; }
    public int VisibleFirstLine { get; init; }
    public int VisibleLastLine { get; init; }
    public string? Mode { get; init; }
    public bool Reloaded { get; init; }
    public List<BridgeDocumentSummary>? OpenDocuments { get; init; }
}

static class AppBridge
{
    static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);

    public static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public static string PipeName =>
        Environment.GetEnvironmentVariable("MDPAD_BRIDGE_PIPE") is { Length: > 0 } custom
            ? custom
            : $"MdPad.Bridge.{Environment.UserName}";

    // 실행 중인 MdPad에 요청을 보낸다. 앱이 꺼져 있거나 응답이 없으면 null.
    public static BridgeResponse? Send(BridgeRequest request, int timeoutMs = 800, string? pipeName = null)
    {
        var target = pipeName ?? PipeName;
        try
        {
            using var client = new NamedPipeClientStream(".", target, PipeDirection.InOut, PipeOptions.CurrentUserOnly);
            client.Connect(timeoutMs);
            using var writer = new StreamWriter(client, Utf8NoBom, leaveOpen: true) { AutoFlush = true };
            using var reader = new StreamReader(client, Utf8NoBom, detectEncodingFromByteOrderMarks: false, leaveOpen: true);

            writer.WriteLine(JsonSerializer.Serialize(request, JsonOptions));
            var line = reader.ReadLine();
            if (string.IsNullOrWhiteSpace(line)) return null;
            return JsonSerializer.Deserialize<BridgeResponse>(line, JsonOptions);
        }
        catch (Exception ex) when (ex is TimeoutException or IOException or UnauthorizedAccessException or JsonException)
        {
            return null;
        }
    }
}

// MdPad 창 쪽 Named Pipe 서버. 요청마다 handler를 호출하고 한 줄 JSON으로 응답한다.
sealed class AppBridgeServer : IDisposable
{
    static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);

    readonly string _pipeName;
    readonly Func<BridgeRequest, Task<BridgeResponse>> _handler;
    readonly CancellationTokenSource _cts = new();

    public AppBridgeServer(Func<BridgeRequest, Task<BridgeResponse>> handler, string? pipeName = null)
    {
        _handler = handler;
        _pipeName = pipeName ?? AppBridge.PipeName;
        _ = Task.Run(() => ListenLoopAsync(_cts.Token));
    }

    async Task ListenLoopAsync(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            NamedPipeServerStream? pipe = null;
            try
            {
                pipe = new NamedPipeServerStream(
                    _pipeName,
                    PipeDirection.InOut,
                    NamedPipeServerStream.MaxAllowedServerInstances,
                    PipeTransmissionMode.Byte,
                    PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);

                await pipe.WaitForConnectionAsync(token);
                var connected = pipe;
                pipe = null;
                _ = Task.Run(() => HandleClientAsync(connected), token);
            }
            catch (OperationCanceledException)
            {
                pipe?.Dispose();
                break;
            }
            catch (Exception)
            {
                pipe?.Dispose();
                try
                {
                    await Task.Delay(250, token);
                }
                catch (OperationCanceledException)
                {
                    break;
                }
            }
        }
    }

    async Task HandleClientAsync(NamedPipeServerStream pipe)
    {
        await using (pipe)
        {
            try
            {
                using var reader = new StreamReader(pipe, Utf8NoBom, detectEncodingFromByteOrderMarks: false, leaveOpen: true);
                using var writer = new StreamWriter(pipe, Utf8NoBom, leaveOpen: true) { AutoFlush = true };

                var line = await reader.ReadLineAsync();
                if (string.IsNullOrWhiteSpace(line)) return;

                BridgeResponse response;
                try
                {
                    var request = JsonSerializer.Deserialize<BridgeRequest>(line, AppBridge.JsonOptions);
                    response = request is null
                        ? new BridgeResponse { Ok = false, Error = "잘못된 요청입니다." }
                        : await _handler(request);
                }
                catch (Exception ex)
                {
                    response = new BridgeResponse { Ok = false, Error = ex.Message };
                }

                await writer.WriteLineAsync(JsonSerializer.Serialize(response, AppBridge.JsonOptions));
            }
            catch (Exception)
            {
                // 클라이언트가 먼저 연결을 끊은 경우 등은 조용히 무시한다.
            }
        }
    }

    public void Dispose()
    {
        _cts.Cancel();
        _cts.Dispose();
    }
}

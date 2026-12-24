using System.Text;
using MdPad.Mcp;

Console.InputEncoding = new UTF8Encoding(false);
Console.OutputEncoding = new UTF8Encoding(false);

var service = new MdPadNotesService();
var server = new McpServer(service);
await server.RunAsync(Console.In, Console.Out);

// 클라이언트가 연결을 닫았다. 아직 올리지 않은 글을 올리고 끝낸다.
service.Sync.Flush();

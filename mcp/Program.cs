using System.Text;
using MdPad.Mcp;

Console.InputEncoding = new UTF8Encoding(false);
Console.OutputEncoding = new UTF8Encoding(false);

var service = new MdPadNotesService();
var server = new McpServer(service);
await server.RunAsync(Console.In, Console.Out);

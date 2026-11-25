#include "fixtures.h"
#include "config.h"
#include <openssl/ssl.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#include <fstream>
#include <iostream>
namespace {
void check(bool ok, const char* message) { if (!ok) throw std::runtime_error(message); }
struct Socket {
    int fd = socket(AF_INET,SOCK_STREAM,0);
    ~Socket() { if (fd >= 0) close(fd); }
};
std::string exchange(const std::string& wire, const std::string& ca) {
    Socket socket;
    check(socket.fd >= 0,"socket");
    timeval timeout{5,0};
    setsockopt(socket.fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
    setsockopt(socket.fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
    sockaddr_in address{}; address.sin_family = AF_INET; address.sin_port = htons(8080);
    inet_pton(AF_INET,"127.0.0.1",&address.sin_addr);
    check(connect(socket.fd,reinterpret_cast<sockaddr*>(&address),sizeof(address)) == 0,"connect");
    std::unique_ptr<SSL_CTX,decltype(&SSL_CTX_free)> ctx(SSL_CTX_new(TLS_client_method()),SSL_CTX_free);
    check(ctx && SSL_CTX_load_verify_locations(ctx.get(),ca.c_str(),nullptr) == 1,"CA");
    SSL_CTX_set_verify(ctx.get(),SSL_VERIFY_PEER,nullptr);
    std::unique_ptr<SSL,decltype(&SSL_free)> ssl(SSL_new(ctx.get()),SSL_free);
    check(ssl && SSL_set_fd(ssl.get(),socket.fd) == 1,"SSL");
    check(SSL_set_tlsext_host_name(ssl.get(),"localhost") == 1 && SSL_set1_host(ssl.get(),"localhost") == 1,"hostname");
    check(SSL_connect(ssl.get()) == 1 && SSL_get_verify_result(ssl.get()) == X509_V_OK,"TLS verify");
    check(SSL_write(ssl.get(),wire.data(),wire.size()) == static_cast<int>(wire.size()),"write");
    std::string response; char buffer[4096]; int count;
    while ((count = SSL_read(ssl.get(),buffer,sizeof(buffer))) > 0) response.append(buffer,count);
    check(!response.empty(),"response"); return response;
}
std::string request(const std::string& verb, const std::string& path,
                    const std::string& headers = "", const std::string& body = "") {
    return verb+" "+path+" HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n"+
        headers+"Content-Length: "+std::to_string(body.size())+"\r\n\r\n"+body;
}
void expect(const std::string& wire, int status, const std::string& ca) {
    auto response = exchange(wire,ca);
    check(response.starts_with("HTTP/1.1 "+std::to_string(status)),"HTTP status");
}
}
int main(int argc, char** argv) {
    try {
        if (argc == 3 && std::string(argv[1]) == "--prepare") {
            fixture::Session session;
            auto directory = std::string(argv[2]);
            std::ofstream(directory+"/jwt.private") << session.rsa;
            std::ofstream(directory+"/jwt.public") << session.public_key();
            std::ofstream(directory+"/ec.private") << session.ec;
            return 0;
        }
        const auto* directory_env = std::getenv("CATALOG_NETWORK_FIXTURES");
        if (!directory_env) { std::cout << "SKIP: HTTPS runtime fixtures not configured\n"; return 77; }
        std::string directory(directory_env), ca = directory+"/tls.crt";
        fixture::Session session;
        session.rsa = catalog::read_file(directory+"/jwt.private");
        session.ec = catalog::read_file(directory+"/ec.private");
        session.now = std::chrono::duration_cast<std::chrono::seconds>(std::chrono::system_clock::now().time_since_epoch()).count();
        auto token = session.token();
        auto headers = [&](const std::string& verb,const std::string& path,const std::string& jti) {
            return "Authorization: DPoP "+token+"\r\nDPoP: "+session.proof(token,verb,path,jti)+"\r\n";
        };
        expect(request("GET","/health"),200,ca);
        expect(request("GET","/api/v1/catalog"),401,ca);
        auto get = request("GET","/api/v1/catalog",headers("GET","/api/v1/catalog","network-read"));
        expect(get,200,ca);
        expect(get,401,ca);
        expect(request("GET","/api/v1/catalog/menus",headers("GET","/api/v1/catalog/menus","network-menus")),200,ca);
        auto admin = "/api/v1/catalog/admin/ingredient-categories";
        expect(request("POST",admin,headers("POST",admin,"network-write")+"Content-Type: application/json\r\n",
            R"({"name":"Network category"})"),201,ca);
        auto duplicate = headers("GET","/api/v1/catalog","network-duplicate");
        duplicate += "DPoP: "+session.proof(token,"GET","/api/v1/catalog","network-duplicate")+"\r\n";
        expect(request("GET","/api/v1/catalog",duplicate),401,ca);
        expect(request("GET","/api/v1/catalog","Authorization: Bearer "+token+"\r\n"),401,ca);
        std::cout << "HTTPS passed: verified TLS, health, snapshot, menus, admin write, replay, duplicate header, no Bearer\n";
    } catch (const std::exception& e) { std::cerr << e.what() << '\n'; return 1; }
}

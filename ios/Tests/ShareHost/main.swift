import UIKit
@main class App: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
       let config=UISceneConfiguration(name:"Main", sessionRole: connectingSceneSession.role)
       config.delegateClass=Scene.self
       return config
    }
}
class Scene:UIResponder, UIWindowSceneDelegate {
    var window:UIWindow?
    func scene(_ scene:UIScene,willConnectTo session:UISceneSession, options connectionOptions:UIScene.ConnectionOptions) {
        guard let scene=scene as? UIWindowScene else{return}
        let window=UIWindow(windowScene:scene)
        self.window = window
        let vc = Controller()
        vc.view.backgroundColor = .white
        window.rootViewController = vc
        window.makeKeyAndVisible()
    }
}
class Controller: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let files = ["UP", "ING"].compactMap { Bundle.main.url(forResource:$0, withExtension:"pdf") }
        let controller = UIActivityViewController(activityItems:files, applicationActivities:nil)
        present(controller,animated:true)
    }
}
